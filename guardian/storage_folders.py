#!/usr/bin/env python3
"""Read-only folder discovery: lists candidate folders, never changes anything."""

from __future__ import annotations

import argparse
import datetime as dt
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from storage_review import GIT_SAFETY, GitStatus, KEEP_MARKER, PROTECTED_WORDS, protected_path, words

GROUPS = ("cache", "review-output", "checkpoint", "project-copy")
CACHE_NAMES = {".build", "deriveddata", "node_modules", "__pycache__", ".pytest_cache"}
# "exports" and "recordings" alone are too weak: asset packs ship Exports folders and recordings
# folders are the owner's to add in the file-level scan.
OUTPUT_WORDS = {"artifacts", "review", "reviews", "captures", "renders", "playblasts"}
# Backups and baselines are protected names in Guardian (storage_review.PROTECTED_WORDS).
CHECKPOINT_PARTS = ("checkpoint", "recovery", "snapshot")
SOURCE_TYPES = {
    ".gd", ".tscn", ".tres", ".blend", ".cpp", ".c", ".h", ".hpp", ".swift", ".py", ".js",
    ".ts", ".cs", ".rs", ".go", ".java", ".kt", ".uproject", ".godot", ".xcodeproj", ".sln",
    ".rpp", ".logicx", ".als", ".flp", ".ptx", ".psd", ".kra", ".aseprite", ".md", ".txt",
    ".docx", ".pages", ".key", ".numbers", ".pdf",
}
GENERATED_TYPES = {
    ".mp4", ".mov", ".m4v", ".mkv", ".avi", ".webm",
    ".png", ".jpg", ".jpeg", ".exr", ".tga", ".tif", ".tiff", ".bmp", ".gif", ".webp", ".hdr",
    ".wav", ".aiff", ".aif", ".flac", ".mp3", ".ogg", ".m4a",
    ".log", ".json", ".csv",
}
# Checkpoint folders must hold mostly known generated or model/state binaries; documents, photos
# and unknown types keep a folder out (AGENTS.md rule 5).
CHECKPOINT_TYPES = {".bin", ".dat", ".ckpt", ".pt", ".pth", ".safetensors", ".npz", ".npy", ".h5",
                    ".onnx", ".pck", ".state"}
GENERATED_SHARE = 0.80
COPY_SHARE = 0.90
GIT_TIMEOUT = 60


class Node:
    """One scanned folder with its own files and, after rolling up, its whole subtree."""

    def __init__(self, path, parent):
        self.path = path
        self.parent = parent
        self.children = []
        self.has_git = False
        self.linked_git = False  # .git is a file: a worktree or submodule of another repository
        self.keep = False
        self.bytes = 0
        self.files = 0
        self.newest = 0.0
        self.generated = 0
        self.binary = 0
        self.sources = 0
        self.repos = 0
        self.keeps = 0

    @property
    def is_cache(self):
        name = self.path.name.lower()
        if name in CACHE_NAMES:
            return True
        return name == "imported" and self.path.parent.name == ".godot"

    def subtree(self):
        stack = [self]
        while stack:
            node = stack.pop()
            yield node
            stack.extend(node.children)


def scan(root, errors):
    """Walk root once and return its Node tree, rolled up bottom-up."""
    device = root.lstat().st_dev
    top = Node(root, None)
    order = []
    stack = [top]
    while stack:
        node = stack.pop()
        order.append(node)
        try:
            entries = list(os.scandir(node.path))
        except OSError:
            errors.append(node.path)
            continue
        for entry in entries:
            read_entry(entry, node, device, stack, errors)
    for node in reversed(order):
        roll_up(node)
    return top


def read_entry(entry, node, device, stack, errors):
    try:
        if entry.name == ".git":
            node.has_git = True
            node.linked_git = not entry.is_dir(follow_symlinks=False)
            return
        info = entry.stat(follow_symlinks=False)
        if entry.is_symlink():
            return
        if entry.is_dir(follow_symlinks=False):
            if info.st_dev == device:
                child = Node(Path(entry.path), node)
                node.children.append(child)
                stack.append(child)
                if Path(entry.name).suffix.lower() in SOURCE_TYPES:
                    node.sources += 1
        elif entry.is_file(follow_symlinks=False):
            add_file(node, entry.name, info)
    except OSError:
        errors.append(entry.path)


def add_file(node, name, info):
    suffix = Path(name).suffix.lower()
    size = info.st_blocks * 512
    node.bytes += size
    node.files += 1
    node.newest = max(node.newest, info.st_mtime)
    if name == KEEP_MARKER:
        node.keep = True
        node.keeps += 1
    if suffix in GENERATED_TYPES:
        node.generated += size
    if suffix in CHECKPOINT_TYPES:
        node.binary += size
    if suffix in SOURCE_TYPES:
        node.sources += 1


def roll_up(node):
    """Add each child's totals into the node. Caches do not count as source or repos."""
    for child in node.children:
        node.bytes += child.bytes
        node.files += child.files
        node.newest = max(node.newest, child.newest)
        node.generated += child.generated
        node.binary += child.binary
        node.keeps += child.keeps
        if not child.is_cache:
            node.sources += child.sources
            node.repos += child.repos + (1 if child.has_git else 0)


def relative(root, path):
    return path.relative_to(root).as_posix()


def iso(timestamp):
    if not timestamp:
        return ""
    return dt.datetime.fromtimestamp(timestamp).replace(microsecond=0).isoformat()


class Git:
    """Small read-only wrapper around the git command line."""

    def __init__(self, root):
        self.status = GitStatus(root)
        self.env = self.status.env
        self.binary = self.status.git
        self.failures = 0

    def run(self, repo, *args):
        if self.binary is None:
            return None
        try:
            done = subprocess.run([self.binary, *GIT_SAFETY, "-C", str(repo), *args], capture_output=True,
                                  env=self.env, timeout=GIT_TIMEOUT)
        except (OSError, subprocess.SubprocessError):
            self.failures += 1
            return None
        return done

    def blobs(self, repo):
        """Return {path: blob id} for the tracked files, or None when git fails."""
        done = self.run(repo, "ls-files", "-s", "-z")
        if done is None or done.returncode != 0:
            return None
        result = {}
        for line in done.stdout.split(b"\x00"):
            if line:
                meta, path = line.split(b"\t", 1)
                result[os.fsdecode(path)] = meta.split()[1].decode()
        return result

    def clean(self, repo):
        done = self.run(repo, "status", "--porcelain")
        if done is None or done.returncode != 0:
            return None
        return not done.stdout.strip()

    def heads(self, repo):
        """Commit ids of every local branch, tag and a detached HEAD, or None on failure."""
        done = self.run(repo, "for-each-ref", "--format=%(objectname) %(*objectname)",
                        "refs/heads", "refs/tags")
        if done is None or done.returncode != 0:
            return None
        found = set()
        for line in done.stdout.decode().splitlines():
            ids = line.split()
            if ids:
                found.add(ids[-1])  # the peeled commit of an annotated tag, else the ref itself
        head = self.run(repo, "rev-parse", "-q", "--verify", "HEAD")
        if head is not None and head.returncode == 0:
            found.add(head.stdout.decode().strip())
        return found

    def stashed(self, repo):
        done = self.run(repo, "stash", "list")
        if done is None or done.returncode != 0:
            return None
        return bool(done.stdout.strip())

    def ignored(self, repo):
        """Ignored entries that are not regenerable caches, or None on failure."""
        done = self.run(repo, "status", "--porcelain", "--ignored", "-z")
        if done is None or done.returncode != 0:
            return None
        found = []
        for entry in done.stdout.split(b"\x00"):
            if entry.startswith(b"!! "):
                path = os.fsdecode(entry[3:]).rstrip("/")
                if Path(path).name.lower() not in CACHE_NAMES | {".godot"}:
                    found.append(path)
        return sorted(found)

    def has_commit(self, repo, sha):
        done = self.run(repo, "cat-file", "-e", sha + "^{commit}")
        return done is not None and done.returncode == 0

    def tracked_inside(self, path):
        """None when the repo index cannot be read, else True if a tracked file is inside."""
        self.status.may_remove(path)
        repo = self.status.repo_at(path.parent)
        if repo is None:
            return False
        index = self.status.tracked.get(repo)
        if index is None:
            return None
        rel = path.relative_to(repo).as_posix()
        prefix = rel + "/"
        return any(item == rel or item.startswith(prefix) for item in index)


def find_copies(root, top, git, errors):
    """Map each repository folder to its copy verdict: (original node, percent, problem)."""
    # Worktrees and submodules share another repository's objects, so "every commit exists in the
    # original" would prove nothing for them; they never take part in copy matching.
    repos = [node for node in top.subtree() if node.has_git and not node.linked_git]
    index = {}
    for node in repos:
        blobs = git.blobs(node.path)
        if blobs:
            index[node.path] = set(blobs.items())
        elif blobs is None:
            errors.append(node.path)
    by_path = {node.path: node for node in repos if node.path in index}

    def rank(node):
        return (node.newest, -len(relative(root, node.path)), node.path.as_posix())

    newer = {}
    for node in by_path.values():
        for other in by_path.values():
            if other is node or rank(other) <= rank(node):
                continue
            if other.path in node.path.parents or node.path in other.path.parents:
                continue
            common = len(index[node.path] & index[other.path])
            share = common / max(len(index[node.path]), len(index[other.path]))
            if share >= COPY_SHARE:
                newer.setdefault(node.path, []).append((share, other))
    verdicts = {}
    for path, matches in newer.items():
        originals = [item for item in matches if item[1].path not in newer]
        if not originals:
            continue
        share, original = max(originals, key=lambda item: (item[0], rank(item[1])))
        verdicts[path] = (original, int(share * 100))
    return verdicts


def copy_problem(git, copy, original):
    """Return why the copy may hold unique work, or None when it is safe to offer."""
    clean = git.clean(copy.path)
    if clean is None:
        return "git failed, so the copy could not be checked"
    if not clean:
        return "has uncommitted changes"
    heads = git.heads(copy.path)
    if heads is None:
        return "git failed, so the branches could not be checked"
    if not all(git.has_commit(original.path, sha) for sha in heads):
        return "has commits the original does not have"
    stashed = git.stashed(copy.path)
    if stashed is None:
        return "git failed, so the stash could not be checked"
    if stashed:
        return "has stashed changes"
    return None


def name_group(node):
    """Group suggested by the folder name and content, or None."""
    name = node.path.name
    if node.is_cache:
        return "cache"
    words = set(re.split(r"[^a-z0-9]+", name.lower()))
    if words & OUTPUT_WORDS:
        if node.bytes and node.generated >= GENERATED_SHARE * node.bytes:
            return "review-output"
        return None
    lowered = name.lower()
    if any(part in lowered for part in CHECKPOINT_PARTS):
        if node.bytes and node.generated + node.binary >= GENERATED_SHARE * node.bytes:
            return "checkpoint"
    return None


def describe(node, group, root, repo_inside):
    name = node.path.name
    if group == "cache":
        return ["%s is a cache that tools rebuild on demand" % name]
    reasons = []
    if group == "review-output":
        share = int(100 * node.generated / node.bytes)
        reasons.append("Named '%s' and %d%% of its bytes are generated files "
                       "(video, images, audio, logs, reports)" % (name, share))
    else:
        share = int(100 * (node.generated + node.binary) / node.bytes)
        reasons.append("Named '%s', a checkpoint-style folder, and %d%% of its bytes are generated "
                       "files or saved model and state data" % (name, share))
    reasons.append("No source or document files inside")
    if repo_inside:
        reasons.append("Nothing in it is tracked or staged in git")
    else:
        reasons.append("It is not inside a git repository")
    return reasons


def discover(root, now=None, recent_days=2, min_bytes=50 * 1024 * 1024):
    """Return candidate and held folders under root. Reads only, writes nothing."""
    root = Path(root).resolve()
    now = time.time() if now is None else now
    if isinstance(now, dt.datetime):
        now = now.timestamp()
    errors = []
    top = scan(root, errors)
    git = Git(root)
    copies = find_copies(root, top, git, errors)
    candidates = []
    held = []

    def entry(node, group):
        return {"path": str(node.path), "relative": relative(root, node.path), "group": group}

    def hold(node, group, reason):
        if node.bytes >= min_bytes:
            row = entry(node, group)
            row.update({"bytes": node.bytes, "reason": reason})
            held.append(row)

    def offer(node, group, reasons, confidence):
        if node.bytes < min_bytes or not node.files:
            return
        flags = ["shared-size"]
        if node.newest and now - node.newest < recent_days * 86400:
            flags.insert(0, "recent")
            confidence = "low"
        row = entry(node, group)
        row.update({"bytes": node.bytes, "files": node.files, "newest": iso(node.newest),
                    "confidence": confidence, "reasons": reasons, "flags": flags})
        candidates.append(row)

    def guarded(node):
        """True when the keep marker or a protection is anywhere inside the folder."""
        if node.keeps:
            return True
        return any(protected_path(item.path) for item in node.subtree())

    stack = list(reversed(top.children))
    while stack:
        node = stack.pop()
        if node.has_git:
            verdict = copies.get(node.path)
            if verdict and not guarded(node):
                original, share = verdict
                where = "copy of %s, %d%% identical" % (relative(root, original.path), share)
                problem = copy_problem(git, node, original)
                if problem:
                    hold(node, "project-copy", "%s (%s)" % (problem, where))
                else:
                    reasons = [where, "Working tree is clean, nothing stashed",
                               "Every branch and tag commit also exists in the original"]
                    confidence = "high" if share == 100 else "medium"
                    ignored = git.ignored(node.path)
                    if ignored is None or ignored:
                        # Git compares tracked files only; ignored files may exist nowhere else.
                        shown = ", ".join(ignored[:3]) if ignored else "unknown"
                        more = " and %d more" % (len(ignored) - 3) if ignored and len(ignored) > 3 else ""
                        reasons.append("Ignored files are not compared with the original: %s%s"
                                       % (shown, more))
                        confidence = "low"
                    offer(node, "project-copy", reasons, confidence)
                    continue
            stack.extend(reversed(node.children))
            continue
        group = name_group(node)
        if group and consider(node, group, git, guarded, hold):
            repo_inside = git.status.repo_at(node.path.parent) is not None
            offer(node, group, describe(node, group, root, repo_inside),
                  "high" if group == "cache" else "medium")
            continue
        stack.extend(reversed(node.children))
    candidates.sort(key=lambda row: (-row["bytes"], row["relative"]))
    totals = {group: 0 for group in GROUPS}
    for row in candidates:
        totals[row["group"]] += row["bytes"]
    return {"root": str(root), "candidates": candidates, "held": held, "totals": totals,
            "errors": len(errors) + git.failures}


def protected_name(node):
    """True when the folder or a folder above it (inside the scan) has a protected name, such as
    assets, source, references, backup or final. Caches are exempt."""
    current = node
    while current is not None and current.parent is not None:
        if words(current.path.name) & PROTECTED_WORDS:
            return True
        current = current.parent
    return False


def consider(node, group, git, guarded, hold):
    """Apply the never-a-candidate rules. Fail closed: held on git trouble, else absent."""
    if group != "cache" and (node.sources or node.repos or protected_name(node)):
        return False
    if guarded(node):
        return False
    tracked = git.tracked_inside(node.path)
    if tracked is None:
        hold(node, group, "git could not be read, so tracked files could not be ruled out")
        return False
    return not tracked


def main():
    parser = argparse.ArgumentParser(description="List candidate folders (read-only).")
    parser.add_argument("--root", required=True)
    parser.add_argument("--min-mb", type=float, default=50)
    parser.add_argument("--json", action="store_true", help="print the result as JSON")
    args = parser.parse_args()
    root = Path(args.root)
    if not root.is_dir():
        parser.error("--root must be an existing folder")
    result = discover(root, min_bytes=int(args.min_mb * 1024 * 1024))
    if args.json:
        print(json.dumps(result, indent=2))
        return
    for row in result["candidates"]:
        print("%-13s %10.1f MB  %s" % (row["group"], row["bytes"] / 1048576, row["relative"]))
    for row in result["held"]:
        print("held          %10.1f MB  %s (%s)" % (row["bytes"] / 1048576, row["relative"],
                                                    row["reason"]))


if __name__ == "__main__":
    main()
