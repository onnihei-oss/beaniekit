#!/usr/bin/env python3
"""Build and check the public tree (readiness report 4b-4d, owner decision D4).

    python3 -B scripts/public_tree.py check [--tree DIR]
    python3 -B scripts/public_tree.py build --out DIR [--ref REF]

`check` lists every line that still holds something personal: the account name, a home path, or a private
term from the owner's local config. It also lists every image, because each kept image needs the owner's
sign-off. It exits 1 when anything personal is found.

`build` exports REF (default HEAD) with `git archive` into a new folder DIR, drops the private folders,
applies the owner's replacements, regenerates PACKAGE_MANIFEST.json, then runs `check` on the result. It
never changes the checkout, never touches history and never pushes. DIR must not exist yet.

The private words live only in `local-config/public-scrub.json` (git-ignored), never in this script:
    {"replace": {"Private Name": "a private project"}, "forbid": ["host-name"], "exclude": ["extra/folder/"],
     "drop_sections": [{"file": "docs/X.md", "heading": "## A heading with a private word", "note": "_Left out._"}]}

Rules that hold no private words are tracked in `scripts/public_tree_rules.json`: paths held back until the
owner says yes (with the reason), and document sections left out of the public copy. `build` also strips
metadata from every image it keeps (scripts/image_metadata.py), and `check` scans binary files for the
private terms and reports any image metadata left.
"""
import argparse
import getpass
import json
import os
from pathlib import Path
import re
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import image_metadata  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ROOT / "local-config" / "public-scrub.json"
# Folders and files that never go public, whatever the config says (D4).
EXCLUDE = ["qa/", "docs/readiness/", "prompts/", ".claude/settings.json", ".claude/settings.local.json",
           "local-config/", "local-data/"]
RULES = ROOT / "scripts" / "public_tree_rules.json"
IMAGES = (".png", ".gif", ".jpg", ".jpeg", ".webp", ".heic", ".icns", ".tif", ".tiff", ".bmp", ".pdf", ".svg")


def home_path(user):
    """The owner's own home folder only; made-up test paths such as /Users/someone are not personal."""
    return re.compile(r"/Users/" + re.escape(user) + r"(?![A-Za-z0-9._-])")


def load_config(path, rules=None):
    data = json.loads(path.read_text()) if path.is_file() else {}
    rules = json.loads(rules.read_text()) if rules is not None and rules.is_file() else {}
    return {"replace": dict(data.get("replace", {})), "forbid": list(data.get("forbid", [])),
            "exclude": list(data.get("exclude", [])) + list(rules.get("exclude", {})),
            "drop_sections": list(rules.get("drop_sections", [])) + list(data.get("drop_sections", [])),
            "substitute": dict(rules.get("substitute", {}))}


def term_pattern(term):
    """A whole-word match of a term (or of a name inside an identifier such as the-name-2026), in any case:
    a host written as HostBox in a heading is as personal as hostbox in a command."""
    return re.compile(r"(?<![A-Za-z0-9])" + re.escape(term) + r"(?![A-Za-z0-9])", re.IGNORECASE)


def personal_patterns(config, user=None):
    user = user or getpass.getuser()
    terms = list(config["replace"]) + config["forbid"] + [user]
    return [("home path", home_path(user))] + [(term, term_pattern(term)) for term in terms if term]


def is_text(path):
    try:
        chunk = path.read_bytes()[:8192]
    except OSError:
        return False
    return b"\x00" not in chunk


def tracked_files(root):
    done = subprocess.run(["git", "-C", str(root), "ls-files", "-z"], capture_output=True, check=True)
    return [root / name for name in done.stdout.decode().split("\x00") if name]


def tree_files(tree):
    return [path for path in Path(tree).rglob("*") if path.is_file() and ".git" not in path.relative_to(tree).parts]


def binary_views(data):
    """A binary file read as Latin-1 and as UTF-16 both ways, so names inside fonts and icons are found too."""
    return [data.decode("latin-1"), data.decode("utf-16-be", "ignore"), data.decode("utf-16-le", "ignore"),
            data[1:].decode("utf-16-be", "ignore")]


def check(files, base, patterns, show=sys.stdout):
    """Prints every personal hit, image metadata left and every image; returns the number of hits."""
    hits = 0
    images = []
    for path in sorted(files):
        relative = path.relative_to(base).as_posix()
        if path.suffix.lower() in IMAGES:
            images.append(relative)
            left = image_metadata.metadata_left(path)
            if left:
                hits += 1
                print("%s: image metadata left: %s" % (relative, ", ".join(left)), file=show)
        if not is_text(path):
            views = binary_views(path.read_bytes())
            for label, pattern in patterns:
                if any(pattern.search(view) for view in views):
                    hits += 1
                    print("%s: binary file has %s" % (relative, label), file=show)
                    break
            continue
        for number, line in enumerate(path.read_text(errors="replace").splitlines(), 1):
            for label, pattern in patterns:
                if pattern.search(line) or pattern.search(relative):
                    hits += 1
                    print("%s:%d: %s" % (relative, number, label), file=show)
                    break
    for label, pattern in patterns:
        for path in files:
            relative = path.relative_to(base).as_posix()
            if pattern.search(relative) and not is_text(path):
                hits += 1
                print("%s: image name has %s" % (relative, label), file=show)
    print("images for the owner's sign-off: %d" % len(images), file=show)
    for relative in images:
        print("  image %s" % relative, file=show)
    print("personal hits: %d" % hits, file=show)
    return hits


def excluded(relative, config):
    for prefix in EXCLUDE + config["exclude"]:
        if relative == prefix.rstrip("/") or relative.startswith(prefix if prefix.endswith("/") else prefix + "/") \
                or relative == prefix:
            return True
    return False


def build(out, ref, config, user=None):
    out = Path(out)
    if out.exists():
        raise SystemExit("The output folder already exists: %s" % out)
    out.mkdir(parents=True)
    archive = subprocess.run(["git", "-C", str(ROOT), "archive", "--format=tar", ref], capture_output=True, check=True)
    subprocess.run(["tar", "-x", "-C", str(out)], input=archive.stdout, check=True)
    removed, changed = [], []
    # A file whose public copy is a neutral stand-in (the stand-ins live in scripts/public_tree_files/).
    for target, source in config.get("substitute", {}).items():
        if not (out / source).is_file() or not (out / target).is_file():
            raise SystemExit("A substitute is missing: %s -> %s" % (source, target))
        (out / target).write_bytes((out / source).read_bytes())
    # Remove only inside the folder this run just created.
    for path in sorted(tree_files(out), reverse=True):
        relative = path.relative_to(out).as_posix()
        if excluded(relative, config):
            path.unlink()
            removed.append(relative)
    for folder in sorted((p for p in out.rglob("*") if p.is_dir()), key=lambda p: len(p.parts), reverse=True):
        if not any(folder.iterdir()):
            folder.rmdir()
    user = user or getpass.getuser()
    replacements = [(home_path(user), "~")] + [(term_pattern(term), shaped(value)) for term, value in config["replace"].items()]
    sections = {}
    for rule in config.get("drop_sections", []):
        sections.setdefault(rule["file"], []).append(rule)
    stripped = []
    for path in tree_files(out):
        relative = path.relative_to(out).as_posix()
        if path.suffix.lower() in IMAGES and image_metadata.strip_file(path):
            stripped.append(relative)
        if not is_text(path):
            continue
        text = path.read_text(errors="replace")
        new = drop_sections(text, sections.get(relative, []))
        for pattern, value in replacements:
            new = pattern.sub(value, new)
        if new != text:
            path.write_text(new)
            changed.append(relative)
    unused = [rule["heading"] for rules in sections.values() for rule in rules if rule.get("_unused", True)]
    if unused:
        raise SystemExit("A drop_sections heading was not found (the document changed?): %s" % unused)
    return removed, changed, stripped


def shaped(value):
    """A replacement that keeps the shape of what it replaces. A name inside an identifier or file name
    (HUSH_ALLOWED, hush-recovery-2026) gets a slug (PRIVATE_PROJECT, private-project) instead of words
    with spaces, so the public copy reads as code and doesn't show where a word was cut out."""
    words = value.split()
    if words and words[0].lower() in ("a", "an", "the") and len(words) > 1:
        words = words[1:]

    def replace(match):
        found = match.group(0)
        text, start, end = match.string, match.start(), match.end()
        lead = text[max(0, start - 3):start].rstrip(" *_`")
        opens = not lead or lead[-1] in ".!?:#|-\n>(\"" or start == 0
        plain = value[:1].upper() + value[1:] if found[:1].isupper() and opens else value
        if " " in found or len(words) < 2:
            return plain
        before = text[start - 1] if start else ""
        after = text[end] if end < len(text) else ""
        file_dot = before == "." or (after == "." and text[end + 1:end + 2].isalnum())
        if found.isupper() or "_" in (before, after) or after == "(":
            slug = "_".join(words)
            return slug.upper() if found.isupper() else slug.lower()
        # A lowercase name in quotes is an identifier (a profile id, a JSON key): slug it.
        quoted = found.islower() and (before in "\"'`" and before or after in "\"'`" and after)
        if quoted or "-" in (before, after) or "/" in (before, after) or file_dot:
            return "-".join(words).lower()
        return plain
    return replace


def drop_sections(text, rules):
    """Replaces the body of each Markdown section whose heading starts with rule["heading"] by rule["note"]."""
    for rule in rules:
        lines = text.split("\n")
        level = rule["heading"].split(" ")[0]
        start = next((i for i, line in enumerate(lines) if line.startswith(rule["heading"])), None)
        if start is None:
            continue
        rule["_unused"] = False
        end = next((i for i in range(start + 1, len(lines))
                    if lines[i].startswith("#") and len(lines[i].split(" ")[0]) <= len(level)), len(lines))
        text = "\n".join(lines[:start + 1] + ["", rule["note"], ""] + lines[end:])
    return text


def regenerate_manifest(out):
    """The public tree has fewer files, so its PACKAGE_MANIFEST.json is rebuilt from its own file list."""
    manifest = out / "PACKAGE_MANIFEST.json"
    if not manifest.is_file():
        return
    data = json.loads(manifest.read_text(encoding="utf-8"))
    files = sorted({path.relative_to(out).as_posix() for path in tree_files(out)} - {"PACKAGE_MANIFEST.json"})
    data["entries"] = [{"path": name} for name in files]
    # Same layout as scripts/update_package_manifest.py, so its --check passes once the tree is committed.
    manifest.write_text(json.dumps(data, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command", required=True)
    one = sub.add_parser("check")
    one.add_argument("--tree")
    two = sub.add_parser("build")
    two.add_argument("--out", required=True)
    two.add_argument("--ref", default="HEAD")
    for command in (one, two):
        command.add_argument("--config", default=str(CONFIG))
    args = parser.parse_args(argv)
    if not Path(args.config).is_file():
        # Without the owner's word list only the account name and home path are checked, so a build would
        # report 0 hits with every private term still in it. Worktrees have no local-config/: pass --config.
        raise SystemExit("No scrub config at %s; pass --config with the owner's public-scrub.json" % args.config)
    config = load_config(Path(args.config), RULES)
    patterns = personal_patterns(config)
    if args.command == "check":
        if args.tree:
            hits = check(tree_files(args.tree), Path(args.tree), patterns)
        else:
            hits = check([p for p in tracked_files(ROOT) if not excluded(p.relative_to(ROOT).as_posix(), config)],
                         ROOT, patterns)
        return 1 if hits else 0
    removed, changed, stripped = build(args.out, args.ref, config)
    regenerate_manifest(Path(args.out))
    print("removed %d files, rewrote %d files, stripped metadata from %d images"
          % (len(removed), len(changed), len(stripped)))
    for relative in changed:
        print("  rewrote %s" % relative)
    hits = check(tree_files(args.out), Path(args.out), patterns)
    return 1 if hits else 0


if __name__ == "__main__":
    sys.exit(main())
