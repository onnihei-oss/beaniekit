#!/usr/bin/env python3
"""Engine for the planned "Clear temporary files" button.

The command line only offers the read-only `plan`. `clear` is the one function that
deletes, and it refuses to run anywhere except a marked test fixture. No real use is
enabled; that needs a separate formal approval under AGENTS rule 4.
"""

from __future__ import annotations

import argparse
import collections
import datetime as dt
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from storage_review import GIT_SAFETY, PROTECTED_WORDS, git_binary, words

DAY = 86400
RECENT_DAYS = 2
LARGE_BYTES = 20 * 1024 ** 3
FIXTURE_PREFIX = "beaniekit-temp-fixture-"
FIXTURE_MARKER = ".beaniekit-temp-fixture"
RECEIPT = "receipt.jsonl"

Location = collections.namedtuple(
    "Location", "id title base depth prefixes kind min_age_days")

LOCATIONS = (
    Location("beaniekit-tests", "BeanieKit test leftovers", "{tmp}", 1,
             ("beaniekit-", "guardian-fixture-", "guardian-extracted."), "test-leftovers", 1),
    Location("claude-scratch", "Claude session scratch", "{tmp}/claude-{uid}", 2,
             None, "scratch", 7),
    Location("codex-work", "Codex per-chat work folders", "{home}/Documents/Codex", 2,
             None, "work", 7),
    Location("codex-runtimes", "Codex runtime installs", "{home}/.cache/codex-runtimes", 1,
             None, "cache", None),
    Location("codex-cache", "Codex cache", "{home}/Library/Caches/com.openai.codex", 1,
             None, "cache", None),
    Location("xcode-derived-data", "Xcode build folders",
             "{home}/Library/Developer/Xcode/DerivedData", 1, None, "cache", None),
    Location("swiftpm-cache", "SwiftPM cache", "{home}/Library/Caches/org.swift.swiftpm", 1,
             None, "cache", None),
    Location("vscode-cpptools", "VS Code C++ cache", "{home}/Library/Caches/vscode-cpptools", 1,
             None, "cache", None),
)

SOURCE_SUFFIXES = {
    ".gd", ".tscn", ".tres", ".blend", ".blend1", ".cpp", ".c", ".h", ".hpp", ".swift",
    ".py", ".js", ".ts", ".cs", ".rs", ".go", ".java", ".kt", ".rpp", ".logicx", ".als",
    ".flp", ".ptx", ".psd", ".kra", ".aseprite", ".md", ".txt", ".doc", ".docx", ".pages",
    ".key", ".numbers", ".pdf", ".xlsx", ".csv", ".json",
}
# Files the owner makes by hand: documents and creative project files, not code or text.
OWNER_SUFFIXES = {
    ".blend", ".blend1", ".rpp", ".logicx", ".als", ".flp", ".ptx", ".psd", ".kra", ".aseprite",
    ".doc", ".docx", ".pages", ".key", ".numbers", ".pdf", ".xlsx",
}
# Which file types hold an item back, per kind. Codex work folders may hold the owner's own work,
# so every source and document type counts. Session scratch counts only owner-made files. Test
# leftovers are copies of this repository and its builds, and caches are rebuilt by their tools.
HOLD_SUFFIXES = {"work": SOURCE_SUFFIXES, "scratch": OWNER_SUFFIXES,
                 "test-leftovers": set(), "cache": set()}
HOLD_NAME_WORDS = {"baseline", "backup", "recovery", "final", "outputs", "results"} | PROTECTED_WORDS


def iso(timestamp):
    """Format a timestamp as UTC ISO text."""
    return dt.datetime.fromtimestamp(timestamp, dt.timezone.utc).isoformat(timespec="seconds")


def is_real_dir(path):
    """True for a directory that is not a symlink."""
    return os.path.isdir(path) and not os.path.islink(path)


def list_names(folder):
    """Sorted entry names of a folder, or an empty list if it cannot be read."""
    try:
        return sorted(os.listdir(folder))
    except OSError:
        return []


def find_items(spec, base):
    """Paths of the candidate items under an existing base, never following symlinks."""
    if not is_real_dir(base):
        return []
    found = []
    for name in list_names(base):
        path = os.path.join(base, name)
        if os.path.islink(path):
            continue
        if spec.depth == 1:
            if spec.prefixes is None or name.startswith(spec.prefixes):
                found.append(path)
        elif is_real_dir(path):
            for child in list_names(path):
                inner = os.path.join(path, child)
                if is_real_dir(inner):
                    found.append(inner)
    return found


def measure(path, suffixes=frozenset()):
    """Walk one item once: bytes, files, newest mtime, git repos, examples of files whose
    suffix is in `suffixes`, and errors."""
    result = {"bytes": 0, "files": 0, "newest": 0.0, "repos": [], "sources": [], "errors": 0}
    try:
        top = os.lstat(path)
    except OSError:
        result["errors"] += 1
        return result
    device = top.st_dev
    pending = [(path, top, False)]
    while pending:
        current, info, in_git = pending.pop()
        result["bytes"] += info.st_blocks * 512
        result["newest"] = max(result["newest"], info.st_mtime)
        if not stat.S_ISDIR(info.st_mode):
            result["files"] += 1
            if not in_git and os.path.splitext(current)[1].lower() in suffixes:
                if len(result["sources"]) < 3:
                    result["sources"].append(os.path.relpath(current, path))
            continue
        try:
            names = os.listdir(current)
        except OSError:
            result["errors"] += 1
            continue
        for name in names:
            child = os.path.join(current, name)
            try:
                child_info = os.lstat(child)
            except OSError:
                result["errors"] += 1
                continue
            if stat.S_ISDIR(child_info.st_mode) and child_info.st_dev != device:
                continue
            if name == ".git" and not in_git:
                result["repos"].append(current)
            pending.append((child, child_info, in_git or name == ".git"))
    return result


def run_git(repo, *args):
    """Run git read-only in a repo; return stdout text or None if git failed."""
    git = git_binary()
    if git is None:
        return None
    env = {key: value for key, value in os.environ.items() if not key.startswith("GIT_")}
    env["GIT_OPTIONAL_LOCKS"] = "0"
    try:
        done = subprocess.run([git, *GIT_SAFETY, "-C", repo, *args], capture_output=True, text=True,
                              env=env, timeout=60)
    except (OSError, subprocess.SubprocessError):
        return None
    return done.stdout if done.returncode == 0 else None


def git_reasons(repos):
    """Hold reasons for repositories with uncommitted, unpushed or unreadable state."""
    reasons = []
    for repo in repos:
        status = run_git(repo, "status", "--porcelain")
        unpushed = run_git(repo, "log", "--branches", "--tags", "--not", "--remotes", "--oneline")
        stashed = run_git(repo, "stash", "list")
        if status is None or unpushed is None or stashed is None:
            reasons.append("a Git repository inside could not be checked")
        if status:
            reasons.append("a Git repository inside has uncommitted changes")
        if unpushed:
            reasons.append("a Git repository inside has commits that are not on any remote")
        if stashed:
            reasons.append("a Git repository inside has stashed changes")
    return list(dict.fromkeys(reasons))


def lsof_paths():
    """Absolute paths of every file a running process has open (one `lsof -Fn` run)."""
    done = subprocess.run(["lsof", "-Fn"], capture_output=True, text=True, timeout=120)
    if done.returncode not in (0, 1):
        raise OSError("lsof failed")
    return [line[1:] for line in done.stdout.splitlines()
            if line.startswith("n/")]


def has_open_file(path, open_paths):
    """True if any open path is the item or inside it."""
    targets = {path, os.path.realpath(path)}
    for target in targets:
        prefix = target + os.sep
        if any(item == target or item.startswith(prefix) for item in open_paths):
            return True
    return False


def name_reason(path):
    """Hold reason when the item's or its parent's name says it may be important."""
    for name in (os.path.basename(path), os.path.basename(os.path.dirname(path))):
        found = words(name) & HOLD_NAME_WORDS
        if found:
            return "its name or its parent's name says '%s'" % sorted(found)[0]
    return None


def hold_reasons(path, kind, info, now, open_paths):
    """All plain-English reasons to hold one measured item (empty means clear)."""
    reasons = git_reasons(info["repos"])
    if info["sources"]:
        reasons.append("it contains files that cannot be regenerated, for example "
                       + ", ".join(info["sources"]))
    reason = name_reason(path)
    if reason:
        reasons.append(reason)
    if now - info["newest"] < RECENT_DAYS * DAY:
        reasons.append("something inside changed in the last 2 days")
    if open_paths is None:
        reasons.append("open files could not be checked")
    elif has_open_file(path, open_paths):
        reasons.append("a running process has a file open inside it")
    if info["bytes"] > LARGE_BYTES:
        reasons.append("much larger than temporary data usually is")
    if info["errors"]:
        reasons.append("some parts could not be read")
    return reasons


def assess(spec, base, path, now, open_paths):
    """Plan one item; None when it is younger than the location's age rule."""
    info = measure(path, HOLD_SUFFIXES.get(spec.kind, SOURCE_SUFFIXES))
    if spec.min_age_days and now - info["newest"] < spec.min_age_days * DAY:
        return None
    reasons = hold_reasons(path, spec.kind, info, now, open_paths)
    relative = os.path.relpath(path, base).replace(os.sep, "/")
    return {
        "id": "%s:%s" % (spec.id, relative), "location": spec.id, "title": spec.title,
        "kind": spec.kind, "path": path, "bytes": info["bytes"], "files": info["files"],
        "newest": iso(info["newest"]), "newest_ts": info["newest"],
        "status": "held" if reasons else "clear", "reasons": reasons,
        "errors": info["errors"],
    }


def current_open_paths():
    """Open paths from lsof, or None when lsof cannot be used."""
    try:
        return lsof_paths()
    except (OSError, subprocess.SubprocessError):
        return None


def plan(home, tmp, uid, now=None, open_paths=None, locations=LOCATIONS):
    """Read-only plan: which temporary items could be cleared and which are held."""
    now = time.time() if now is None else now
    if open_paths is None:
        open_paths = current_open_paths()
    else:
        open_paths = list(open_paths)
    items = []
    errors = 0
    for spec in locations:
        base = spec.base.format(home=home, tmp=tmp, uid=uid)
        for path in find_items(spec, base):
            item = assess(spec, base, path, now, open_paths)
            if item is not None:
                errors += item["errors"]
                items.append(item)
    totals = {"clear": 0, "held": 0}
    for item in items:
        totals[item["status"]] += item["bytes"]
    return {"items": items, "totals": totals, "errors": errors}


def fixture_problem(fixture_root):
    """Why a folder is not a marked test fixture, or None when it is one."""
    root = os.path.realpath(fixture_root)
    temp = os.path.realpath(tempfile.gettempdir())
    if os.path.commonpath([root, temp]) != temp or root == temp:
        return "the fixture is not inside the temporary folder"
    if not os.path.basename(root).startswith(FIXTURE_PREFIX):
        return "the fixture folder name does not start with " + FIXTURE_PREFIX
    marker = os.path.join(root, FIXTURE_MARKER)
    try:
        if not stat.S_ISREG(os.lstat(marker).st_mode):
            return "the fixture marker is not a regular file"
    except OSError:
        return "the fixture marker file is missing"
    return None


def resolved_inside(root, path):
    """The real path of `path` when it sits strictly inside `root` with no symlink anywhere
    between the root and the item (the item included), else None. Deleting this resolved path
    leaves no symlink that could be swapped between the check and the delete."""
    real_root = os.path.realpath(root)
    real = os.path.realpath(path)
    if real == real_root or os.path.commonpath([real_root, real]) != real_root:
        return None
    current = real_root
    for part in os.path.relpath(real, real_root).split(os.sep):
        current = os.path.join(current, part)
        if os.path.islink(current):
            return None
    if os.path.islink(path):
        return None
    return real


def validate_request(plan_result, approved_ids, fixture_root):
    """Raise ValueError unless the fixture and every approved id are acceptable."""
    problem = fixture_problem(fixture_root)
    if problem:
        raise ValueError(problem)
    if not getattr(shutil.rmtree, "avoids_symlink_attacks", False):
        raise ValueError("this platform's rmtree is not safe against symlink attacks")
    by_id = {item["id"]: item for item in plan_result["items"]}
    chosen = []
    for item_id in dict.fromkeys(approved_ids):
        item = by_id.get(item_id)
        if item is None:
            raise ValueError("not in the plan: " + item_id)
        if item["status"] != "clear":
            raise ValueError("held items cannot be cleared: " + item_id)
        real = resolved_inside(fixture_root, item["path"])
        if real is None:
            raise ValueError("outside the fixture: " + item_id)
        chosen.append(dict(item, real_path=real))
    return chosen


def write_receipt(fixture_root, record):
    """Append one JSON line to the receipt and force it to disk."""
    record = dict(record, time=iso(time.time()))
    with open(os.path.join(fixture_root, RECEIPT), "a", encoding="utf-8") as handle:
        handle.write(json.dumps(record, sort_keys=True) + "\n")
        handle.flush()
        os.fsync(handle.fileno())


def replan(item, now, open_paths):
    """Plan one item again using its location's rules."""
    spec = next((spec for spec in LOCATIONS if spec.id == item["location"]), None)
    if spec is None:
        spec = Location(item["location"], item["title"], "", 1, None, item["kind"], None)
    return assess(spec, os.path.dirname(item["path"]), item["path"], now, open_paths)


def changed_since_plan(item, now, open_paths):
    """True when a fresh look at the item no longer matches the plan."""
    fresh = replan(item, now, open_paths)
    return (fresh is None or fresh["status"] != "clear"
            or fresh["newest_ts"] != item["newest_ts"] or fresh["bytes"] != item["bytes"])


def delete_item(path):
    """Delete one item without following symlinks; return the first error text or None."""
    problems = []
    if os.path.isdir(path) and not os.path.islink(path):
        shutil.rmtree(path, onerror=lambda func, target, exc: problems.append(str(exc[1])))
    else:
        try:
            os.unlink(path)
        except OSError as error:
            problems.append(str(error))
    return problems[0] if problems else None


def clear(plan_result, approved_ids, fixture_root, now=None, open_paths=None):
    """Delete approved, still-clear items. Only ever runs inside a marked test fixture."""
    chosen = validate_request(plan_result, approved_ids, fixture_root)
    now = time.time() if now is None else now
    open_now = current_open_paths() if open_paths is None else list(open_paths)
    summary = {"deleted": [], "skipped": [], "failed": [], "freed_bytes": 0}
    for item in chosen:
        if changed_since_plan(item, now, open_now):
            summary["skipped"].append({"id": item["id"], "reason": "changed since the plan"})
            write_receipt(fixture_root, {"event": "skipped", "id": item["id"],
                                         "reason": "changed since the plan"})
            continue
        write_receipt(fixture_root, {"event": "deleting", "id": item["id"], "path": item["path"]})
        error = delete_item(item["real_path"])
        left = measure(item["real_path"]) if os.path.lexists(item["real_path"]) else None
        if error is None and left is None:
            summary["deleted"].append(item["id"])
            summary["freed_bytes"] += item["bytes"]
            write_receipt(fixture_root, {"event": "deleted", "id": item["id"],
                                         "bytes": item["bytes"]})
            continue
        partly = left is not None and left["files"] < item["files"]
        reason = ("partly deleted: " if partly else "") + (error or "item still exists")
        if left is not None:
            summary["freed_bytes"] += max(0, item["bytes"] - left["bytes"])
        summary["failed"].append({"id": item["id"], "reason": reason})
        write_receipt(fixture_root, {"event": "failed", "id": item["id"], "error": error,
                                     "partly deleted": partly})
    return summary


def print_plan(result):
    """Plain-text view of a plan."""
    for item in result["items"]:
        print("%-5s %12d  %s  %s" % (item["status"], item["bytes"], item["id"],
                                      "; ".join(item["reasons"])))
    print("clear %d bytes, held %d bytes" % (result["totals"]["clear"], result["totals"]["held"]))


def main(argv=None):
    """Command line: only the read-only `plan` exists."""
    parser = argparse.ArgumentParser(description="Read-only temporary-file planner")
    commands = parser.add_subparsers(dest="command", required=True)
    plan_parser = commands.add_parser("plan", help="list what could be cleared; deletes nothing")
    plan_parser.add_argument("--json", action="store_true")
    plan_parser.add_argument("--home", default=str(Path.home()))
    plan_parser.add_argument("--tmp", default="/private/tmp")
    plan_parser.add_argument("--uid", default=str(os.getuid()))
    args = parser.parse_args(argv)
    result = plan(args.home, args.tmp, args.uid)
    if args.json:
        print(json.dumps(result, indent=2, sort_keys=True))
    else:
        print_plan(result)
    return 0


if __name__ == "__main__":
    sys.exit(main())
