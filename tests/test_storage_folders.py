import json
"""Synthetic trees for the read-only folder discovery. Nothing outside temp roots is touched."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "guardian"))
import storage_folders as folders

DAY = 86400
LATER = time.time() + 30 * DAY  # "now" far enough ahead that fresh fixtures are not recent
GIT = shutil.which("git")


def git(repo, *args):
    command = [GIT, "-C", str(repo), "-c", "user.name=t", "-c", "user.email=t@example.invalid",
               "-c", "commit.gpgsign=false", *args]
    return subprocess.run(command, check=True, capture_output=True, text=True).stdout


def write(path, size=2000):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b"x" * size)


def make_repo(path, files, ignore=""):
    path.mkdir(parents=True, exist_ok=True)
    subprocess.run([GIT, "init", "-q", str(path)], check=True, capture_output=True)
    if ignore:
        (path / ".gitignore").write_text(ignore)
    for name in files:
        write(path / name)
    git(path, "add", "-A")
    git(path, "commit", "-q", "-m", "first")


def age(folder, days):
    """Set every file mtime under folder (outside .git) to days ago."""
    stamp = time.time() - days * DAY
    for base, names, files in os.walk(folder):
        names[:] = [name for name in names if name != ".git"]
        for file in files:
            os.utime(os.path.join(base, file), (stamp, stamp))


@unittest.skipUnless(GIT, "requires git")
class StorageFoldersTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()

    def find(self, **kwargs):
        kwargs.setdefault("now", LATER)
        kwargs.setdefault("min_bytes", 0)
        return folders.discover(self.root, **kwargs)

    def relatives(self, result):
        return {row["relative"]: row for row in result["candidates"]}

    def test_ignored_artifacts_of_videos_is_review_output(self):
        make_repo(self.root / "proj", ["src/main.gd"], ignore="artifacts/\n")
        write(self.root / "proj/artifacts/run1.mp4", 9000)
        write(self.root / "proj/artifacts/run.log", 500)
        found = self.relatives(self.find())
        row = found["proj/artifacts"]
        self.assertEqual(row["group"], "review-output")
        self.assertEqual(row["files"], 2)
        self.assertIn("shared-size", row["flags"])
        self.assertEqual(row["path"], str(self.root / "proj/artifacts"))

    def test_tracked_media_folder_is_absent(self):
        make_repo(self.root / "proj", ["renders/clip.mp4", "renders/more.mp4"])
        result = self.find()
        self.assertNotIn("proj/renders", self.relatives(result))

    def test_name_alone_is_not_enough(self):
        write(self.root / "docs/review/a.png", 3000)
        write(self.root / "docs/review/notes.bin", 20000)
        self.assertEqual(self.find()["candidates"], [])

    def test_renders_with_a_blend_file_is_absent(self):
        write(self.root / "art/renders/shot.mp4", 9000)
        write(self.root / "art/renders/scene.blend", 100)
        self.assertEqual(self.find()["candidates"], [])

    def test_regenerable_caches(self):
        write(self.root / "a/.build/obj.o")
        write(self.root / "b/node_modules/pkg/index.js")
        write(self.root / "c/.godot/imported/tex.ctex")
        write(self.root / "c/.godot/editor/state.cfg")
        write(self.root / "d/imported/tex.ctex")
        found = self.relatives(self.find())
        self.assertEqual(found["a/.build"]["group"], "cache")
        self.assertEqual(found["b/node_modules"]["confidence"], "high")
        self.assertEqual(found["c/.godot/imported"]["group"], "cache")
        self.assertNotIn("d/imported", found)
        self.assertNotIn("c/.godot", found)

    def test_checkpoints_of_binaries(self):
        write(self.root / "work/checkpoints/step1.bin", 5000)
        write(self.root / "work/old_baseline/state.dat", 5000)
        write(self.root / "work/Recovery-2/with.py", 5000)
        found = self.relatives(self.find())
        self.assertEqual(found["work/checkpoints"]["group"], "checkpoint")
        # Baselines and backups are protected names in Guardian, so they are never listed.
        self.assertNotIn("work/old_baseline", found)
        self.assertNotIn("work/Recovery-2", found)

    def test_nested_candidate_is_reported_once(self):
        write(self.root / "p/artifacts/a.mp4", 5000)
        write(self.root / "p/artifacts/renders/b.mp4", 5000)
        write(self.root / "p/artifacts/.build/c.o", 100)
        rows = [row["relative"] for row in self.find()["candidates"]]
        self.assertEqual(rows, ["p/artifacts"])

    def test_hidden_cache_inside_non_candidate_is_found(self):
        write(self.root / "p/src/main.py")
        write(self.root / "p/.hidden/.build/c.o", 100)
        self.assertEqual([r["relative"] for r in self.find()["candidates"]],
                         ["p/.hidden/.build"])

    def copy_fixture(self):
        make_repo(self.root / "orig", ["a.md", "b/c.gd", "d.bin", "e.bin"] + ["f%d.bin" % n for n in range(6)])
        shutil.copytree(self.root / "orig", self.root / "orig copy", symlinks=True)
        age(self.root / "orig copy", 10)
        return self.root / "orig copy"

    def test_clean_project_copy_is_a_candidate_with_percent(self):
        self.copy_fixture()
        result = self.find()
        row = self.relatives(result)["orig copy"]
        self.assertEqual(row["group"], "project-copy")
        self.assertIn("copy of orig, 100% identical", row["reasons"])
        self.assertNotIn("orig", self.relatives(result))
        self.assertEqual(result["held"], [])

    def test_partly_identical_copy_states_the_percentage(self):
        copy = self.copy_fixture()
        (copy / "e.bin").write_bytes(b"different")
        git(copy, "commit", "-q", "-am", "edit")
        git(self.root / "orig", "fetch", "-q", str(copy), "HEAD")
        age(copy, 10)
        row = self.relatives(self.find())["orig copy"]
        self.assertIn("copy of orig, 90% identical", row["reasons"])

    def test_copy_with_uncommitted_change_is_held(self):
        copy = self.copy_fixture()
        (copy / "a.md").write_text("edited")
        age(copy, 10)
        result = self.find()
        self.assertNotIn("orig copy", self.relatives(result))
        self.assertEqual(len(result["held"]), 1)
        self.assertIn("has uncommitted changes", result["held"][0]["reason"])
        self.assertIn("100% identical", result["held"][0]["reason"])

    def test_copy_with_extra_commit_is_held(self):
        copy = self.copy_fixture()
        git(copy, "commit", "-q", "--allow-empty", "-m", "only here")
        age(copy, 10)
        result = self.find()
        self.assertNotIn("orig copy", self.relatives(result))
        self.assertIn("has commits the original does not have", result["held"][0]["reason"])

    def test_copy_with_a_stash_is_held(self):
        copy = self.copy_fixture()
        (copy / "a.md").write_text("stashed edit")
        git(copy, "stash", "-q")
        age(copy, 10)
        result = self.find()
        self.assertNotIn("orig copy", self.relatives(result))
        self.assertIn("has stashed changes", result["held"][0]["reason"])

    def test_copy_with_a_commit_only_on_a_tag_is_held(self):
        copy = self.copy_fixture()
        git(copy, "commit", "-q", "--allow-empty", "-m", "tagged only")
        git(copy, "tag", "-a", "-m", "keep", "v1")
        git(copy, "reset", "-q", "--hard", "HEAD~1")
        age(copy, 10)
        result = self.find()
        self.assertNotIn("orig copy", self.relatives(result))
        self.assertIn("has commits the original does not have", result["held"][0]["reason"])

    def test_copy_with_ignored_files_says_so_and_is_low_confidence(self):
        make_repo(self.root / "orig", ["a.md"] + ["f%d.bin" % n for n in range(9)], ignore="renders/\n.build/\n")
        write(self.root / "orig/.build/cache.o")
        shutil.copytree(self.root / "orig", self.root / "orig copy", symlinks=True)
        write(self.root / "orig copy/renders/only-here.mov")
        age(self.root / "orig copy", 10)
        row = self.relatives(self.find())["orig copy"]
        self.assertEqual(row["confidence"], "low")
        ignored = [reason for reason in row["reasons"] if reason.startswith("Ignored files")]
        self.assertEqual(ignored, ["Ignored files are not compared with the original: renders"])

    def test_checkpoint_name_with_documents_or_unknown_types_is_absent(self):
        write(self.root / "work/backups/taxes.xlsx", 5000)
        write(self.root / "work/backups/photo.heic", 5000)
        write(self.root / "work/snapshots/state.bin", 1000)
        write(self.root / "work/snapshots/notes.numbers2", 5000)
        found = self.relatives(self.find())
        self.assertNotIn("work/backups", found)
        self.assertNotIn("work/snapshots", found)

    def test_dissimilar_repos_are_not_copies(self):
        make_repo(self.root / "one", ["a.md", "b.md", "c.md"])
        make_repo(self.root / "two", ["x.md", "y.md", "z.md"])
        result = self.find()
        self.assertEqual(result["candidates"], [])
        self.assertEqual(result["held"], [])

    def test_recent_folder_is_flagged_and_low(self):
        write(self.root / "p/artifacts/a.mp4", 5000)
        row = self.relatives(self.find(now=time.time()))["p/artifacts"]
        self.assertIn("recent", row["flags"])
        self.assertEqual(row["confidence"], "low")
        quiet = self.relatives(self.find())["p/artifacts"]
        self.assertNotIn("recent", quiet["flags"])
        self.assertEqual(quiet["confidence"], "medium")

    def test_keep_marker_folder_is_absent(self):
        write(self.root / "p/artifacts/a.mp4", 5000)
        write(self.root / "p/artifacts/sub/b.mp4", 5000)
        (self.root / "p/artifacts/sub" / folders.KEEP_MARKER).write_text("")
        write(self.root / "q/.build/c.o")
        (self.root / "q/.build" / folders.KEEP_MARKER).write_text("")
        self.assertEqual(self.find()["candidates"], [])

    def test_symlink_to_outside_folder_is_not_followed(self):
        with tempfile.TemporaryDirectory() as outside:
            write(Path(outside) / "artifacts/big.mp4", 50000)
            write(self.root / "p/keep.bin", 10)
            os.symlink(outside, self.root / "p/artifacts")
            os.symlink(Path(outside) / "artifacts", self.root / "p/renders")
            result = self.find()
        self.assertEqual(result["candidates"], [])

    def test_min_bytes_filters_small_candidates(self):
        write(self.root / "p/artifacts/a.mp4", 5000)
        self.assertEqual(self.find(min_bytes=10 ** 9)["candidates"], [])

    def test_sorted_by_size_with_totals(self):
        write(self.root / "a/.build/small.o", 4000)
        write(self.root / "b/artifacts/big.mp4", 90000)
        result = self.find()
        sizes = [row["bytes"] for row in result["candidates"]]
        self.assertEqual(sizes, sorted(sizes, reverse=True))
        self.assertEqual(result["totals"]["cache"], sizes[1])
        self.assertEqual(result["totals"]["review-output"], sizes[0])
        self.assertEqual(result["errors"], 0)

    def test_scan_is_read_only(self):
        write(self.root / "p/artifacts/a.mp4", 5000)
        make_repo(self.root / "r", ["a.md"])
        before = sorted((str(p), p.stat().st_mtime) for p in self.root.rglob("*"))
        self.find()
        after = sorted((str(p), p.stat().st_mtime) for p in self.root.rglob("*"))
        self.assertEqual(before, after)

    def test_runs_through_the_process_host_like_the_app(self):
        write(self.root / "game/.build/out.o", 4000)
        repo = Path(__file__).resolve().parents[1]
        done = subprocess.run([sys.executable, "-B", str(repo / "scripts/process_host.py"),
                               "guardian/storage_folders.py", "--root", str(self.root), "--min-mb", "0", "--json"],
                              capture_output=True, text=True, timeout=60, cwd=repo)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual([row["relative"] for row in json.loads(done.stdout)["candidates"]], ["game/.build"])

    def test_output_under_a_protected_name_is_absent(self):
        # Found in the supervised home scan: an asset pack's Exports folder inside source_assets.
        write(self.root / "game/source_assets/pack/Exports/a.png", 5000)
        write(self.root / "game/source_assets/pack/renders/b.png", 5000)
        write(self.root / "game/final/renders/c.mp4", 5000)
        write(self.root / "game/build/renders/d.mp4", 5000)
        found = self.relatives(self.find())
        self.assertEqual(set(found), {"game/build/renders"})

    def test_worktrees_are_never_project_copies(self):
        # Found in the supervised home scan: git worktrees share one object store, so the
        # "commit exists in the original" check proves nothing for them.
        make_repo(self.root / "main", ["a.md"] + ["f%d.bin" % n for n in range(9)])
        git(self.root / "main", "worktree", "add", "-q", str(self.root / "main-wt"), "-b", "side")
        write(self.root / "main-wt/.build/out.o", 4000)
        age(self.root / "main-wt", 10)
        result = self.find()
        found = self.relatives(result)
        self.assertNotIn("main-wt", found)
        self.assertNotIn("main", found)
        self.assertEqual(found["main-wt/.build"]["group"], "cache")
        self.assertEqual(result["held"], [])

    def test_never_lists_tracked_or_source_files(self):
        make_repo(self.root / "proj", ["src/main.gd", "renders/tracked.mp4", "docs/notes.md"],
                  ignore="artifacts/\nout/\n.build/\n")
        write(self.root / "proj/artifacts/a.mp4", 9000)
        write(self.root / "proj/artifacts/logs/b.log", 100)
        write(self.root / "proj/out/review/c.mp4", 9000)
        write(self.root / "proj/.build/x.swift", 300)
        write(self.root / "proj/mixed/review/d.mp4", 9000)
        write(self.root / "proj/mixed/review/d.py", 9000)
        write(self.root / "other/checkpoints/e.bin", 9000)
        write(self.root / "other/captures/f.png", 9000)
        write(self.root / "other/captures/notes.md", 90)
        self.copy_fixture()
        result = self.find()
        self.assertTrue(result["candidates"])
        tracked = set()
        for repo in ("proj", "orig", "orig copy"):
            for name in git(self.root / repo, "ls-files").split("\n"):
                if name:
                    tracked.add(self.root / repo / name)
        for row in result["candidates"]:
            if row["group"] == "project-copy":
                continue
            for base, names, files in os.walk(row["path"]):
                for file in files:
                    path = Path(base) / file
                    self.assertNotIn(path, tracked)
                    if row["group"] != "cache":
                        self.assertNotIn(path.suffix.lower(), folders.SOURCE_TYPES, path)


if __name__ == "__main__":
    unittest.main()
