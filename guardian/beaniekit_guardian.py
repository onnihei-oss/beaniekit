#!/usr/bin/env python3
"""BeanieKit Storage Guardian v0.1.

Safe-by-default local storage tooling. Scans are read-only. Moves and remote
archives require --apply. Mutation commands are disabled in Sprint 0 pending safety acceptance.
Remote-byte verification is not restore proof or permission to remove originals.

Python 3.10+, macOS/Linux. Rclone and restic are optional, separate tools.
"""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import itertools
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import Any

VERSION = "0.2.0"
DEFAULT_CONFIG = Path.home() / ".config" / "beaniekit" / "config.json"
VIDEO_EXTS = {".mp4", ".mov", ".mkv", ".avi", ".webm"}
SKIP_EXTS = {".crdownload", ".part", ".download", ".tmp"}
CATEGORIES = {
    "Installers": {".dmg", ".pkg", ".iso"},
    "Archives": {".zip", ".7z", ".rar", ".tar", ".gz", ".tgz", ".xz"},
    "Documents": {".pdf", ".docx", ".doc", ".txt", ".md", ".epub"},
    "Images": {".png", ".jpg", ".jpeg", ".heic", ".webp", ".gif", ".tiff"},
    "Audio-Video": {".mp3", ".wav", ".flac", ".aiff", ".mp4", ".mov", ".mkv"},
}
# A default configuration is intentionally non-destructive and does not guess
# where the user's captures or projects are located.
CONFIG_TEMPLATE = {
    "version": 1,
    "downloads": {
        "path": "",
        "sorted_path": "",
        "minimum_age_days": 7,
    },
    "captures": {
        "sources": [],
        "minimum_age_days": 14,
        "archive_grace_days": 7,
        "rclone_remote": "",
    },
    "projects": [],
}


class GuardianError(Exception):
    pass


def utcnow() -> str:
    return dt.datetime.now(dt.timezone.utc).isoformat()


def path_from(value: str) -> Path:
    if not isinstance(value, str) or not value.strip():
        raise GuardianError("Select an explicit absolute folder path first; no default scan root.")
    expanded = Path(os.path.expanduser(value))
    if not expanded.is_absolute() or ".." in expanded.parts:
        raise GuardianError("Folder paths must be absolute and may not contain '..'.")
    return expanded


PROJECT_MARKERS = {".git", "project.godot", "Package.swift", "CMakeLists.txt", "pyproject.toml"}
PROTECTED_SUFFIXES = {".photoslibrary", ".photolibrary", ".logicx", ".band", ".reaper", ".app"}
MAX_SCAN_FILES = 50000


def validate_scan_root(value: str, cfg: dict) -> Path:
    root = path_from(value)
    home = Path.home().resolve()
    broad = {Path("/"), home, home / "Documents", home / "Desktop", home / "Movies"}
    protected = [home / "Library", home / "Pictures", home / "Music",
                 Path("/System"), Path("/Library"), Path("/Applications"), Path("/usr")]
    if root in broad or any(root == p or root.is_relative_to(p) or p.is_relative_to(root) for p in protected):
        raise GuardianError(f"Protected or overly broad scan root: {root}")
    for component in [root, *root.parents]:
        if component.is_symlink():
            raise GuardianError(f"Symlink in scan root: {component}; select the physical folder.")
        if component.suffix.lower() in PROTECTED_SUFFIXES:
            raise GuardianError(f"Protected library/package: {component}")
        if any((component / marker).exists() or (component / marker).is_symlink() for marker in PROJECT_MARKERS):
            raise GuardianError(f"Project source tree is protected: {component}")
    for project in cfg.get("projects", []):
        if isinstance(project, dict) and project.get("path"):
            protected_root = path_from(project["path"]).resolve()
            if root == protected_root or root.is_relative_to(protected_root):
                raise GuardianError(f"Configured project is protected: {root}")
    if not root.is_dir():
        raise GuardianError(f"Selected folder unavailable: {root}")
    return root


def iter_selected_files(root: Path, cfg: dict, recursive: bool, errors: list[str], observations=None, max_entries=None, root_descriptor=None):
    """Walk using pinned directory descriptors; do not follow a replaced path.

    O_NOFOLLOW applies to every directory component. No file contents are read.
    A concurrent rename may make displayed paths stale, so these are previews,
    never action receipts. No mutation can be authorized from these results.
    """
    limit = MAX_SCAN_FILES if max_entries is None else min(MAX_SCAN_FILES, max_entries)
    def excluded(path, reason, info=None):
        if observations is not None:
            observations.append({"relativePath": str(path.relative_to(root)) or ".", "decision": "keep", "reason": reason,
                                 "bytes": info.st_size if info is not None and stat.S_ISREG(info.st_mode) else 0,
                                 "identity": [info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns] if info is not None else []})
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    root_fd = os.dup(root_descriptor) if root_descriptor is not None else os.open("/", flags)
    try:
        for component in (() if root_descriptor is not None else root.parts[1:]):
            next_fd = os.open(component, flags, dir_fd=root_fd)
            os.close(root_fd)
            root_fd = next_fd
        seen = [0]
        root_device = os.fstat(root_fd).st_dev
        project_roots = [path_from(p["path"]).resolve() for p in cfg.get("projects", [])
                         if isinstance(p, dict) and p.get("path")]

        def walk(fd, directory, depth):
            if depth > 64:
                errors.append(f"Depth limit reached: {directory}")
                return
            # Probe markers by descriptor before applying enumeration limits.
            # A late or dangling .git entry must still protect the whole tree.
            for marker in PROJECT_MARKERS:
                try:
                    os.stat(marker, dir_fd=fd, follow_symlinks=False)
                except FileNotFoundError:
                    continue
                except OSError as exc:
                    errors.append(f"Cannot verify project protection for {directory}: {exc}")
                    return
                errors.append(f"Skipped protected project tree: {directory}")
                excluded(directory, "Protected project tree; contents not inspected")
                return
            with os.scandir(fd) as entries:
                names = sorted(entry.name for entry in itertools.islice(entries, limit + 1))
            if len(names) > limit:
                errors.append(f"Directory entry limit reached: {directory}")
                names = names[:limit]
            if PROJECT_MARKERS.intersection(names):
                errors.append(f"Skipped protected project tree: {directory}")
                return
            for name in names:
                if seen[0] >= limit:
                    return
                seen[0] += 1
                path = directory / name
                if name.startswith("."):
                    excluded(path, "Hidden entry; contents not inspected")
                    continue
                if any(path == p or path.is_relative_to(p) for p in project_roots):
                    continue
                try:
                    st = os.stat(name, dir_fd=fd, follow_symlinks=False)
                    if stat.S_ISDIR(st.st_mode) and recursive and path.suffix.lower() not in PROTECTED_SUFFIXES:
                        if st.st_dev != root_device:
                            errors.append(f"Skipped filesystem boundary: {path}")
                            excluded(path, "Unexpected filesystem boundary; contents not inspected", st)
                            continue
                        child = os.open(name, flags, dir_fd=fd)
                        try:
                            opened = os.fstat(child)
                            if opened.st_dev != root_device or (opened.st_dev, opened.st_ino) != (st.st_dev, st.st_ino):
                                errors.append(f"Directory identity changed: {path}")
                                continue
                            yield from walk(child, path, depth + 1)
                        finally:
                            os.close(child)
                    elif stat.S_ISDIR(st.st_mode):
                        excluded(path, "Protected package/library or nonrecursive folder; contents not inspected", st)
                    elif stat.S_ISREG(st.st_mode) and st.st_nlink == 1:
                        yield path, st
                    else:
                        excluded(path, "Link or unsupported file; never followed", st)
                except OSError as exc:
                    errors.append(f"Cannot inspect {path.name}: {exc}")
        yield from walk(root_fd, root, 0)
        if seen[0] >= limit:
            errors.append(f"Stopped scanning {root}: entry limit reached ({limit}).")
    finally:
        os.close(root_fd)


def require_preview_only(apply: bool) -> None:
    if apply:
        raise GuardianError("Storage mutations are disabled in Sprint 0. Restore proof, protection rules, "
                            "failure testing and separate owner approval are required.")


def atomic_write_json(path: Path, data: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, name = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as out:
            json.dump(data, out, indent=2, ensure_ascii=False)
            out.write("\n")
            out.flush()
            os.fsync(out.fileno())
        os.chmod(name, 0o600)
        os.replace(name, path)
    finally:
        if os.path.exists(name):
            os.unlink(name)


def read_config(path: Path) -> dict[str, Any]:
    if not path.is_file():
        raise GuardianError(f"Missing config: {path}. Run 'init' first.")
    try:
        cfg = json.loads(path.read_text(encoding="utf-8"))
    except (json.JSONDecodeError, UnicodeDecodeError) as e:
        raise GuardianError(f"Invalid configuration: {e}") from e
    if not isinstance(cfg, dict) or cfg.get("version") != 1:
        raise GuardianError("Unsupported configuration version (expected 1).")
    captures = cfg.get("captures", {})
    if not isinstance(captures, dict) or not isinstance(captures.get("sources", []), list):
        raise GuardianError("captures.sources must be a list")
    if not isinstance(cfg.get("downloads", {}), dict):
        raise GuardianError("downloads must be an object")
    if not isinstance(cfg.get("projects", []), list):
        raise GuardianError("projects must be a list")
    return cfg


def config_init(path: Path) -> dict[str, str]:
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    try:
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    except FileExistsError:
        return {"status": "existing", "config": str(path)}
    with os.fdopen(fd, "w", encoding="utf-8") as out:
        json.dump(CONFIG_TEMPLATE, out, indent=2)
        out.write("\n")
    return {"status": "created", "config": str(path)}


def is_safe_regular_file(path: Path, allowed_root: Path) -> bool:
    """Never traverse out of configured roots or work on symlinks."""
    try:
        file_stat = path.lstat()
        if not stat.S_ISREG(file_stat.st_mode) or file_stat.st_nlink > 1:
            return False
        return path.resolve(strict=True).is_relative_to(allowed_root.resolve(strict=True))
    except OSError:
        return False


def file_age_days(st: os.stat_result) -> float:
    # ctime is change time on macOS: if a file is touched/moved recently,
    # treat it as newer, even if its content-modified timestamp is old.
    return max(0.0, (time.time() - max(st.st_mtime, st.st_ctime)) / 86400)


def classify_download(path: Path) -> str:
    for category, extensions in CATEGORIES.items():
        if path.suffix.lower() in extensions:
            return category
    return "Other"


def scan_downloads(cfg: dict[str, Any]) -> tuple[list[dict], list[str]]:
    section = cfg.get("downloads", {})
    if not section.get("path"):
        return [], ["Downloads scan not configured: select a folder explicitly."]
    errors: list[str] = []
    candidates: list[dict] = []
    try:
        root = validate_scan_root(section["path"], cfg)
        minimum = max(0, int(section.get("minimum_age_days", 7)))
        for path, st in iter_selected_files(root, cfg, False, errors):
            category = classify_download(path)
            # Unknown types and personal originals are protected, not 'Other' moves.
            if category not in {"Installers", "Archives"}:
                continue
            age = file_age_days(st)
            if age >= minimum:
                candidates.append({"path": str(path), "name": path.name, "bytes": st.st_size,
                                   "age_days": round(age, 1), "category": category,
                                   "action": "organize-preview"})
    except (GuardianError, OSError, ValueError) as exc:
        errors.append(str(exc))
    return candidates, errors


def scan_captures(cfg: dict[str, Any], manifest: dict) -> tuple[list[dict], list[str]]:
    section = cfg.get("captures", {})
    minimum = max(1, int(section.get("minimum_age_days", 14)))
    candidates: list[dict] = []
    errors: list[str] = []
    seen_paths = set()
    for source in section.get("sources", []):
        if not isinstance(source, dict) or not source.get("path"):
            errors.append("Capture source missing an explicit folder.")
            continue
        try:
            root = validate_scan_root(source["path"], cfg)
            for path, st in iter_selected_files(root, cfg, True, errors):
                if str(path) in seen_paths or path.suffix.lower() not in VIDEO_EXTS:
                    continue
                seen_paths.add(str(path))
                age = file_age_days(st)
                if age < minimum:
                    continue
                entry = manifest.get("items", {}).get(str(path), {})
                recorded = bool(entry.get("status") == "verified" and entry.get("size") == st.st_size
                                and entry.get("mtime_ns") == st.st_mtime_ns)
                candidates.append({"path": str(path), "name": path.name,
                                   "project": str(source.get("name", "Unlabelled")), "bytes": st.st_size,
                                   "age_days": round(age, 1), "archived": False,
                                   "legacy_remote_receipt": recorded,
                                   "verification": "not-reverified-no-restore-proof",
                                   "action": "archive-preview"})
        except (GuardianError, OSError, ValueError) as exc:
            errors.append(str(exc))
    return candidates, errors


def manifest_path(config_path: Path) -> Path:
    return config_path.with_name("archive-manifest.json")


def read_manifest(config_path: Path) -> dict:
    p = manifest_path(config_path)
    if not p.exists():
        return {"version": 1, "items": {}}
    try:
        data = json.loads(p.read_text(encoding="utf-8"))
        if data.get("version") != 1 or not isinstance(data.get("items"), dict):
            raise ValueError("Unknown manifest format")
        return data
    except (OSError, ValueError) as e:
        raise GuardianError(f"Archive manifest invalid; refusing to proceed: {e}") from e


def scan(cfg: dict, config_path: Path | None = None) -> dict:
    manifest = read_manifest(config_path) if config_path else {"items": {}}
    downloads, d_errors = scan_downloads(cfg)
    captures, c_errors = scan_captures(cfg, manifest)
    disk = shutil.disk_usage(Path.home())
    return {
        "version": VERSION, "generated_at": utcnow(), "read_only": True,
        "removal_eligible_bytes": 0, "mutations_enabled": False,
        "disk": {"total": disk.total, "used": disk.used, "free": disk.free},
        "summary": {
            "download_candidates": len(downloads),
            "download_candidate_bytes": sum(f["bytes"] for f in downloads),
            "capture_candidates": len(captures),
            "capture_candidate_bytes": sum(f["bytes"] for f in captures),
            "verified_capture_bytes": sum(f["bytes"] for f in captures if f["archived"]),
        },
        "downloads": downloads, "captures": captures,
        "errors": d_errors + c_errors,
        "configured_archive": bool(cfg.get("captures", {}).get("rclone_remote")),
    }


def digest_file(path: Path) -> str:
    sha = hashlib.sha256()
    with path.open("rb") as input_file:
        for block in iter(lambda: input_file.read(4 * 1024 * 1024), b""):
            sha.update(block)
    return sha.hexdigest()


def remote_digest(remote_file: str) -> str:
    if not shutil.which("rclone"):
        raise GuardianError("rclone is not installed or not on PATH")
    sha = hashlib.sha256()
    # Read back the actual remote bytes instead of trusting size-only matches.
    proc = subprocess.Popen(["rclone", "cat", remote_file], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    assert proc.stdout is not None
    try:
        for block in iter(lambda: proc.stdout.read(4 * 1024 * 1024), b""):
            sha.update(block)
        stderr = proc.stderr.read().decode("utf-8", errors="replace") if proc.stderr else ""
        if proc.wait() != 0:
            raise GuardianError(f"Remote checksum read failed: {stderr.strip()}")
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
    return sha.hexdigest()


def _source_roots(cfg: dict) -> list[tuple[str, Path]]:
    roots = []
    for item in cfg.get("captures", {}).get("sources", []):
        if isinstance(item, dict) and item.get("name") and item.get("path"):
            roots.append((str(item["name"]), path_from(item["path"])))
    return roots


def _source_for(path: Path, cfg: dict) -> tuple[str, Path] | None:
    for name, root in _source_roots(cfg):
        if root.is_dir() and is_safe_regular_file(path, root):
            return name, root
    return None


def _safe_remote_file(remote: str, project: str, relative_path: Path, digest: str, st: os.stat_result) -> str:
    # Sanitise project label and all file components for remote storage.
    safe_project = re.sub(r"[^A-Za-z0-9_-]", "_", project)[:80] or "Project"
    safe_parts = [re.sub(r"[^A-Za-z0-9_. -]", "_", part)[:110] or "item"
                  for part in relative_path.parts]
    filename = Path(safe_parts[-1])
    stamped = f"{filename.stem}__{digest[:16]}{filename.suffix}"
    yearmonth = dt.datetime.fromtimestamp(st.st_mtime, dt.timezone.utc).strftime("%Y/%m")
    segment = "/".join(["Captures", safe_project, yearmonth, *safe_parts[:-1], stamped])
    return remote.rstrip("/") + "/" + segment


def archive_captures(cfg: dict, config_path: Path, apply: bool) -> dict:
    require_preview_only(apply)
    report = scan(cfg, config_path)
    pending = [x for x in report["captures"] if not x["archived"]]
    remote = str(cfg.get("captures", {}).get("rclone_remote", "")).strip()
    if apply and not remote:
        raise GuardianError("Set captures.rclone_remote in config before archiving")
    if apply and not shutil.which("rclone"):
        raise GuardianError("rclone must be installed to archive")
    if not apply:
        return {"dry_run": True, "count": len(pending), "bytes": sum(x["bytes"] for x in pending), "files": pending}
    manifest = read_manifest(config_path)
    results = []
    for entry in pending:
        path = Path(entry["path"])
        source = _source_for(path, cfg)
        if not source:
            results.append({"path": str(path), "status": "skipped", "reason": "outside capture roots"})
            continue
        project, root = source
        try:
            first = path.stat()
            sha = digest_file(path)
            second = path.stat()
            if (first.st_size, first.st_mtime_ns, first.st_ino) != (second.st_size, second.st_mtime_ns, second.st_ino):
                raise GuardianError("File changed during checksum")
            destination = _safe_remote_file(remote, project, path.relative_to(root), sha, second)
            command = subprocess.run(["rclone", "copyto", str(path), destination], capture_output=True, text=True, timeout=7200)
            if command.returncode:
                raise GuardianError(f"Copy failed: {command.stderr.strip()}")
            if remote_digest(destination) != sha:
                raise GuardianError("Remote bytes did not match source SHA-256")
            last = path.stat()
            if (second.st_size, second.st_mtime_ns, second.st_ino) != (last.st_size, last.st_mtime_ns, last.st_ino):
                raise GuardianError("Source changed during remote verification")
            manifest["items"][str(path)] = {
                "status": "verified", "project": project,
                "remote": destination, "sha256": sha,
                "size": last.st_size, "mtime_ns": last.st_mtime_ns,
                "verified_at": utcnow(),
            }
            atomic_write_json(manifest_path(config_path), manifest)
            results.append({"path": str(path), "status": "verified", "remote": destination})
        except (OSError, subprocess.SubprocessError, GuardianError) as e:
            results.append({"path": str(path), "status": "failed", "reason": str(e)})
    return {"dry_run": False, "results": results,
            "verified": sum(x["status"] == "verified" for x in results)}


def prune_verified(cfg: dict, config_path: Path, apply: bool, confirm: str) -> dict:
    """No deletion implementation is exposed in Sprint 0, even with old receipts."""
    require_preview_only(apply)
    return {"dry_run": True, "enabled": False, "count": 0, "bytes": 0, "files": [],
            "reason": "Permanent removal disabled; upload receipts are not restore proof."}


def tidy_downloads(cfg: dict, apply: bool) -> dict:
    require_preview_only(apply)
    candidates, errors = scan_downloads(cfg)
    return {"dry_run": True, "count": len(candidates), "files": candidates, "errors": errors}


def backup_projects(cfg: dict, apply: bool) -> dict:
    require_preview_only(apply)
    roots = []
    for project in cfg.get("projects", []):
        if not isinstance(project, dict) or not project.get("path"):
            continue
        directory = path_from(project["path"])
        if directory.is_dir():
            roots.append(str(directory))
    if not apply:
        return {"dry_run": True, "paths": roots,
                "repository_configured": bool(os.getenv("RESTIC_REPOSITORY")),
                "password_configured": bool(os.getenv("RESTIC_PASSWORD_FILE") or os.getenv("RESTIC_PASSWORD_COMMAND"))}
    if not roots:
        raise GuardianError("No existing projects configured for backup")
    if not shutil.which("restic"):
        raise GuardianError("restic is not installed")
    if not os.getenv("RESTIC_REPOSITORY") or not (os.getenv("RESTIC_PASSWORD_FILE") or os.getenv("RESTIC_PASSWORD_COMMAND")):
        raise GuardianError("Set RESTIC_REPOSITORY and RESTIC_PASSWORD_FILE or RESTIC_PASSWORD_COMMAND in the environment")
    args = ["restic", "backup", "--json", "--tag", "beaniekit-projects"]
    for exclude in ["node_modules", ".godot/imported", "DerivedData", ".venv"]:
        args.extend(["--exclude", f"**/{exclude}/**"])
    args.extend(roots)
    p = subprocess.run(args, capture_output=True, text=True, timeout=14400)
    if p.returncode:
        raise GuardianError(f"Backup failed: {p.stderr[-1400:]}")
    return {"dry_run": False, "status": "backup_command_succeeded",
            "next_step": "Run periodic restic check --read-data and test restores.",
            "report_tail": p.stdout[-1800:]}


def print_output(data: Any, json_output: bool) -> None:
    if json_output:
        print(json.dumps(data, indent=2, ensure_ascii=False))
    else:
        print(json.dumps(data, indent=2, ensure_ascii=False))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="BeanieKit Storage Guardian (safe-by-default)")
    parser.add_argument("--config", default=str(DEFAULT_CONFIG), help="Path to JSON configuration")
    subs = parser.add_subparsers(dest="command", required=True)
    for cmd in ("init", "scan", "tidy-downloads", "archive-captures", "prune-verified", "backup-projects"):
        sp = subs.add_parser(cmd)
        sp.add_argument("--json", action="store_true", help="Machine-readable JSON output")
        if cmd in {"tidy-downloads", "archive-captures", "prune-verified", "backup-projects"}:
            sp.add_argument("--apply", action="store_true", help="Disabled in Sprint 0; only previews are available")
        if cmd == "prune-verified":
            sp.add_argument("--confirm", default="", help="Explicit confirmation phrase for permanent deletion")
    preview = subs.add_parser("scan-folder", help="Read-only scan of one explicitly selected folder; no config writes")
    preview.add_argument("--path", required=True)
    preview.add_argument("--kind", choices=("downloads", "captures"), default="downloads")
    preview.add_argument("--json", action="store_true")
    planned = subs.add_parser("plan-folder", help="Bounded read-only metadata plan; never an executable receipt")
    planned.add_argument("--path", required=True)
    planned.add_argument("--kind", choices=("downloads", "captures"), required=True)
    planned.add_argument("--destination", default="")
    args = parser.parse_args(argv)
    try:
        if args.command == "plan-folder":
            # Isolated Python does not search the script directory. Load only our fixed sibling.
            import importlib.util
            module_path = Path(__file__).with_name("archive_plan.py")
            if module_path.is_symlink() or module_path.resolve().parent != Path(__file__).resolve().parent:
                raise GuardianError("Redirected plan module is not allowed")
            spec = importlib.util.spec_from_file_location("archive_plan", module_path)
            module = importlib.util.module_from_spec(spec)
            sys.modules["beaniekit_guardian"] = sys.modules[__name__]
            spec.loader.exec_module(module)
            print_output(module.build_plan(args.path, args.kind, args.destination), True)
            return 0
        if args.command == "scan-folder":
            selected = validate_scan_root(args.path, {})
            cfg = {"downloads": {}, "captures": {"sources": []}}
            if args.kind == "downloads":
                cfg["downloads"] = {"path": str(selected), "minimum_age_days": 7}
            else:
                cfg["captures"]["sources"] = [{"name": "Selected captures", "path": str(selected)}]
            print_output(scan(cfg), True)
            return 0
        config_path = path_from(args.config)
        if args.command == "init":
            result = config_init(config_path)
        else:
            cfg = read_config(config_path)
            if args.command == "scan":
                result = scan(cfg, config_path)
            elif args.command == "tidy-downloads":
                result = tidy_downloads(cfg, args.apply)
            elif args.command == "archive-captures":
                result = archive_captures(cfg, config_path, args.apply)
            elif args.command == "prune-verified":
                result = prune_verified(cfg, config_path, args.apply, args.confirm)
            elif args.command == "backup-projects":
                result = backup_projects(cfg, args.apply)
            else:
                raise GuardianError("Unknown command")
        print_output(result, args.json)
        return 0
    except (GuardianError, OSError, ValueError, TypeError) as e:
        print_output({"error": str(e), "command": args.command}, True)
        return 1


if __name__ == "__main__":
    sys.exit(main())
