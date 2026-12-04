"""Tests for the temporary-file planner and the fixture-only delete. Every tree is built under
a throwaway temp root; nothing outside it is planned or deleted."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "guardian"))
import temp_cleanup as tc

DAY = 86400
NOW = time.time()
GIT = shutil.which("git")


def git(repo, *args):
    command = [GIT, "-C", str(repo), "-c", "user.name=t", "-c", "user.email=t@example.invalid",
               "-c", "commit.gpgsign=false", *args]
    return subprocess.run(command, check=True, capture_output=True, text=True).stdout


def write(path, size=2000):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b"x" * size)
    return path


def age(path, days):
    """Set every mtime under path (folders too) to `days` before NOW."""
    stamp = NOW - days * DAY
    for folder, names, files in os.walk(path, topdown=False):
        for name in files + names:
            full = os.path.join(folder, name)
            os.utime(full, (stamp, stamp), follow_symlinks=False)
    os.utime(path, (stamp, stamp), follow_symlinks=False)


def make_pushed_repo(path, remote):
    """A repo with one commit pushed to a local bare remote (clean, nothing unpushed)."""
    Path(path).mkdir(parents=True, exist_ok=True)
    git(path, "init", "-q", "-b", "main")
    write(Path(path) / "data.bin")
    git(path, "add", "-A")
    git(path, "commit", "-q", "-m", "one")
    git(path, "init", "--bare", "-q", str(remote))
    git(path, "remote", "add", "origin", str(remote))
    git(path, "push", "-q", "-u", "origin", "main")


class Fixture(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp(prefix="beaniekit-temp-fixture-")).resolve()
        self.addCleanup(self.remove_root, self.root)
        (self.root / tc.FIXTURE_MARKER).write_text("test fixture\n")
        self.home = self.root / "home"
        self.tmp = self.root / "tmp"
        self.home.mkdir()
        self.tmp.mkdir()
        self.uid = 501

    @staticmethod
    def remove_root(root):
        for folder, names, _files in os.walk(root):
            for name in names:
                full = os.path.join(folder, name)
                if not os.path.islink(full):
                    os.chmod(full, 0o700)
        shutil.rmtree(root, ignore_errors=True)

    def plan(self, open_paths=(), **kwargs):
        return tc.plan(str(self.home), str(self.tmp), self.uid, now=NOW,
                       open_paths=open_paths, **kwargs)

    def by_id(self, result):
        return {item["id"]: item for item in result["items"]}

    def make_old(self, path, days=10, size=2000):
        write(Path(path) / "data.bin", size)
        age(path, days)
        return Path(path)


class DiscoveryTests(Fixture):
    def test_beaniekit_tests_names_and_age(self):
        for name in ("beaniekit-a", "guardian-fixture-b", "guardian-extracted.c"):
            self.make_old(self.tmp / name, 3)
        self.make_old(self.tmp / "other-thing", 3)
        self.make_old(self.tmp / "beaniekit-fresh", 0.2)
        result = self.plan()
        self.assertEqual(sorted(self.by_id(result)), [
            "beaniekit-tests:beaniekit-a", "beaniekit-tests:guardian-extracted.c",
            "beaniekit-tests:guardian-fixture-b"])
        self.assertEqual(self.by_id(result)["beaniekit-tests:beaniekit-a"]["status"], "clear")

    def test_claude_scratch_depth_and_age(self):
        base = self.tmp / "claude-501"
        self.make_old(base / "proj" / "session1" / "deeper" / "x", 10)
        self.make_old(base / "proj" / "session1", 10)
        self.make_old(base / "proj" / "session2", 3)
        write(base / "loose-file.txt")
        self.assertEqual(sorted(self.by_id(self.plan())), ["claude-scratch:proj/session1"])

    def test_codex_work_depth_and_age(self):
        base = self.home / "Documents" / "Codex"
        self.make_old(base / "2026-11-01" / "chat-a", 10)
        self.make_old(base / "2026-11-27" / "chat-b", 1)
        self.assertEqual(sorted(self.by_id(self.plan())), ["codex-work:2026-11-01/chat-a"])

    def test_cache_locations_have_no_age_rule(self):
        places = {
            "codex-runtimes": self.home / ".cache" / "codex-runtimes",
            "codex-cache": self.home / "Library" / "Caches" / "com.openai.codex",
            "xcode-derived-data": self.home / "Library" / "Developer" / "Xcode" / "DerivedData",
            "swiftpm-cache": self.home / "Library" / "Caches" / "org.swift.swiftpm",
            "vscode-cpptools": self.home / "Library" / "Caches" / "vscode-cpptools",
        }
        for base in places.values():
            write(base / "entry" / "note.json")  # cache kind: source types do not hold
            age(base / "entry", 5)
        found = self.by_id(self.plan())
        self.assertEqual(sorted(found), sorted("%s:entry" % name for name in places))
        self.assertTrue(all(item["status"] == "clear" for item in found.values()))
        self.assertTrue(all(item["kind"] == "cache" for item in found.values()))

    def test_missing_bases_are_skipped(self):
        result = self.plan()
        self.assertEqual(result, {"items": [], "totals": {"clear": 0, "held": 0}, "errors": 0})

    def test_symlinked_base_is_ignored(self):
        elsewhere = self.root / "elsewhere"
        self.make_old(elsewhere / "proj" / "session", 10)
        os.symlink(elsewhere, self.tmp / "claude-501")
        self.assertEqual(self.plan()["items"], [])

    def test_symlinked_item_is_not_listed(self):
        elsewhere = self.make_old(self.root / "elsewhere" / "real", 10)
        os.symlink(elsewhere, self.tmp / "beaniekit-link")
        self.assertEqual(self.plan()["items"], [])

    def test_measurement(self):
        item = self.tmp / "beaniekit-m"
        write(item / "a.bin", 5000)
        write(item / "sub" / "b.bin", 100)
        age(item, 4)
        found = self.plan()["items"][0]
        self.assertEqual(found["files"], 2)
        self.assertGreaterEqual(found["bytes"], 5000)
        self.assertEqual(found["newest_ts"], NOW - 4 * DAY)
        self.assertEqual(found["location"], "beaniekit-tests")


class HoldRuleTests(Fixture):
    def only(self, result):
        self.assertEqual(len(result["items"]), 1)
        return result["items"][0]

    def reasons(self, item):
        return " | ".join(item["reasons"])

    def test_git_uncommitted(self):
        item = self.tmp / "beaniekit-repo"
        make_pushed_repo(item, self.root / "remote.git")
        write(item / "new.bin")
        age(item, 5)
        held = self.only(self.plan())
        self.assertEqual(held["status"], "held")
        self.assertIn("uncommitted", self.reasons(held))

    def test_git_stash_holds(self):
        item = self.tmp / "beaniekit-repo"
        make_pushed_repo(item, self.root / "remote.git")
        (item / "data.bin").write_bytes(b"stashed edit")
        git(item, "stash", "-q")
        age(item, 5)
        held = self.only(self.plan())
        self.assertEqual(held["status"], "held")
        self.assertIn("stashed", self.reasons(held))

    def test_git_unpushed(self):
        item = self.tmp / "beaniekit-repo"
        make_pushed_repo(item, self.root / "remote.git")
        write(item / "more.bin")
        git(item, "add", "-A")
        git(item, "commit", "-q", "-m", "two")
        age(item, 5)
        held = self.only(self.plan())
        self.assertEqual(held["status"], "held")
        self.assertIn("not on any remote", self.reasons(held))

    def test_git_clean_and_pushed_is_clear(self):
        item = self.tmp / "beaniekit-repo"
        make_pushed_repo(item, self.root / "remote.git")
        age(item, 5)
        self.assertEqual(self.only(self.plan())["status"], "clear")

    def test_git_failure_holds(self):
        item = self.tmp / "beaniekit-repo"
        make_pushed_repo(item, self.root / "remote.git")
        age(item, 5)
        with mock.patch.object(tc, "run_git", return_value=None):
            held = self.only(self.plan())
        self.assertEqual(held["status"], "held")
        self.assertIn("could not be checked", self.reasons(held))

    def test_source_files_hold_codex_work_folders(self):
        item = self.home / "Documents" / "Codex" / "2026-11-01" / "chat"
        write(item / "deep" / "player.GD")
        write(item / "notes.md")
        age(item, 10)
        held = self.only(self.plan())
        self.assertEqual(held["status"], "held")
        self.assertIn("deep/player.GD", self.reasons(held))

    def test_scratch_holds_only_owner_made_files(self):
        session = self.tmp / "claude-501" / "project" / "session"
        write(session / "notes.md")
        write(session / "result.json")
        write(session / "tool.py")
        age(session, 10)
        self.assertEqual(self.only(self.plan())["status"], "clear")
        write(session / "draft.docx")
        age(session, 10)
        held = self.only(self.plan())
        self.assertEqual(held["status"], "held")
        self.assertIn("draft.docx", self.reasons(held))

    def test_test_leftovers_are_repo_copies_so_source_files_do_not_hold(self):
        item = self.tmp / "beaniekit-ui.abc123"
        write(item / "Sources" / "App.swift")
        write(item / "guardian" / "engine.py")
        age(item, 5)
        self.assertEqual(self.only(self.plan())["status"], "clear")

    def test_source_examples_limited_to_three(self):
        item = self.home / "Documents" / "Codex" / "2026-11-01" / "chat"
        for number in range(6):
            write(item / ("f%d.py" % number))
        age(item, 10)
        text = self.reasons(self.only(self.plan()))
        self.assertEqual(text.count(".py"), 3)

    def test_protected_or_baseline_names(self):
        self.make_old(self.tmp / "beaniekit-Baseline-run", 5)
        self.make_old(self.home / "Documents" / "Codex" / "Backup-2026" / "chat", 10)
        self.make_old(self.home / "Documents" / "Codex" / "2026-11-01" / "chat", 10)
        self.make_old(self.home / "Library" / "Caches" / "vscode-cpptools" / "assets", 5)
        found = self.by_id(self.plan())
        self.assertEqual(found["beaniekit-tests:beaniekit-Baseline-run"]["status"], "held")
        self.assertEqual(found["codex-work:Backup-2026/chat"]["status"], "held")
        self.assertEqual(found["vscode-cpptools:assets"]["status"], "held")
        self.assertEqual(found["codex-work:2026-11-01/chat"]["status"], "clear")
        self.assertIn("name", self.reasons(found["codex-work:Backup-2026/chat"]))

    def test_recent_change_holds(self):
        item = self.home / "Library" / "Caches" / "com.openai.codex" / "entry"
        self.make_old(item, 5)
        os.utime(item / "data.bin", (NOW - 3600, NOW - 3600))
        held = self.only(self.plan())
        self.assertEqual(held["status"], "held")
        self.assertIn("last 2 days", self.reasons(held))

    def test_open_file_holds(self):
        item = self.make_old(self.tmp / "beaniekit-open", 5)
        held = self.only(self.plan(open_paths=[str(item / "data.bin")]))
        self.assertEqual(held["status"], "held")
        self.assertIn("process has a file open", self.reasons(held))

    def test_open_file_elsewhere_does_not_hold(self):
        self.make_old(self.tmp / "beaniekit-open", 5)
        self.make_old(self.tmp / "beaniekit-open2", 5)
        result = self.plan(open_paths=[str(self.tmp / "beaniekit-open2" / "data.bin")])
        found = self.by_id(result)
        self.assertEqual(found["beaniekit-tests:beaniekit-open"]["status"], "clear")
        self.assertEqual(found["beaniekit-tests:beaniekit-open2"]["status"], "held")

    def test_lsof_failure_holds_everything(self):
        self.make_old(self.tmp / "beaniekit-a", 5)
        self.make_old(self.tmp / "beaniekit-b", 5)
        with mock.patch.object(tc, "lsof_paths", side_effect=OSError("no lsof")):
            result = tc.plan(str(self.home), str(self.tmp), self.uid, now=NOW)
        self.assertEqual(len(result["items"]), 2)
        for item in result["items"]:
            self.assertEqual(item["status"], "held")
            self.assertIn("open files could not be checked", item["reasons"])
        self.assertEqual(result["totals"]["clear"], 0)

    def test_lsof_output_is_parsed(self):
        done = subprocess.CompletedProcess([], 0, stdout="p1\nfcwd\nn/a/b\nn(deleted)\nn/c d\n")
        with mock.patch.object(tc.subprocess, "run", return_value=done):
            self.assertEqual(tc.lsof_paths(), ["/a/b", "/c d"])

    def test_very_large_holds(self):
        self.make_old(self.tmp / "beaniekit-big", 5)
        with mock.patch.object(tc, "LARGE_BYTES", 1):
            held = self.only(self.plan())
        self.assertEqual(held["status"], "held")
        self.assertIn("much larger than temporary data usually is", held["reasons"])

    def test_several_reasons_and_totals(self):
        caches = self.home / "Library" / "Caches" / "com.openai.codex"
        item = self.make_old(caches / "final-entry", 5)
        self.make_old(caches / "plain", 5)
        write(item / "fresh.bin")
        os.utime(item / "fresh.bin", (NOW - 3600, NOW - 3600))
        result = self.plan(open_paths=[str(item / "data.bin")])
        held = self.by_id(result)["codex-cache:final-entry"]
        self.assertGreaterEqual(len(held["reasons"]), 3)
        self.assertGreater(result["totals"]["held"], 0)
        self.assertGreater(result["totals"]["clear"], 0)


class CommandLineTests(Fixture):
    def test_plan_json_cli_is_read_only(self):
        item = self.make_old(self.tmp / "beaniekit-a", 5)
        script = Path(tc.__file__).resolve()
        done = subprocess.run(
            [sys.executable, "-B", str(script), "plan", "--json", "--home", str(self.home),
             "--tmp", str(self.tmp), "--uid", "501"], capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(json.loads(done.stdout)["items"][0]["id"], "beaniekit-tests:beaniekit-a")
        self.assertTrue(item.exists())

    def test_cli_has_no_delete_verb(self):
        script = Path(tc.__file__).resolve()
        for verb in ("clear", "delete"):
            done = subprocess.run([sys.executable, "-B", str(script), verb],
                                  capture_output=True, text=True)
            self.assertNotEqual(done.returncode, 0)


class ClearTests(Fixture):
    def setUp(self):
        super().setUp()
        self.a = self.make_old(self.tmp / "beaniekit-a", 5)
        self.b = self.make_old(self.tmp / "beaniekit-b", 5)
        self.keep = self.make_old(self.tmp / "beaniekit-keep", 5)
        self.plan_result = self.plan()

    def clear(self, ids, root=None, plan_result=None, **kwargs):
        kwargs.setdefault("now", NOW)
        kwargs.setdefault("open_paths", [])
        return tc.clear(plan_result or self.plan_result, ids, str(root or self.root), **kwargs)

    def all_exist(self):
        return all(path.exists() for path in (self.a, self.b, self.keep))

    def receipt(self):
        path = self.root / tc.RECEIPT
        if not path.exists():
            return []
        return [json.loads(line) for line in path.read_text().splitlines()]

    def test_refuses_without_marker(self):
        (self.root / tc.FIXTURE_MARKER).unlink()
        with self.assertRaises(ValueError):
            self.clear(["beaniekit-tests:beaniekit-a"])
        self.assertTrue(self.all_exist())

    def test_refuses_marker_that_is_a_symlink(self):
        marker = self.root / tc.FIXTURE_MARKER
        marker.unlink()
        write(self.root / "real-marker", 1)
        os.symlink(self.root / "real-marker", marker)
        with self.assertRaises(ValueError):
            self.clear(["beaniekit-tests:beaniekit-a"])
        self.assertTrue(self.all_exist())

    def test_refuses_outside_tempdir(self):
        elsewhere = self.root / "not-the-temp-dir"
        elsewhere.mkdir()
        with mock.patch.object(tempfile, "gettempdir", return_value=str(elsewhere)):
            with self.assertRaises(ValueError):
                self.clear(["beaniekit-tests:beaniekit-a"])
        self.assertTrue(self.all_exist())

    def test_refuses_wrong_prefix(self):
        other = Path(tempfile.mkdtemp(prefix="other-")).resolve()
        self.addCleanup(self.remove_root, other)
        (other / tc.FIXTURE_MARKER).write_text("x")
        tmp = other / "tmp"
        item = self.make_old(tmp / "beaniekit-a", 5)
        result = tc.plan(str(other / "home"), str(tmp), 501, now=NOW, open_paths=[])
        with self.assertRaises(ValueError):
            tc.clear(result, ["beaniekit-tests:beaniekit-a"], str(other), now=NOW, open_paths=[])
        self.assertTrue(item.exists())

    def test_refuses_held_unknown_and_outside_ids(self):
        held = self.make_old(self.tmp / "beaniekit-final-x", 5)
        result = self.plan()
        with self.assertRaises(ValueError):
            self.clear(["beaniekit-tests:beaniekit-final-x"], plan_result=result)
        with self.assertRaises(ValueError):
            self.clear(["beaniekit-tests:nope"], plan_result=result)
        with self.assertRaises(ValueError):
            self.clear(["beaniekit-tests:beaniekit-a", "beaniekit-tests:nope"], plan_result=result)
        self.assertTrue(held.exists())
        self.assertTrue(self.all_exist())
        self.assertEqual(self.receipt(), [])

    def test_refuses_path_outside_fixture(self):
        other = Path(tempfile.mkdtemp(prefix="other-")).resolve()
        self.addCleanup(self.remove_root, other)
        item = self.make_old(other / "tmp" / "beaniekit-out", 5)
        result = tc.plan(str(other / "home"), str(other / "tmp"), 501, now=NOW, open_paths=[])
        with self.assertRaises(ValueError):
            self.clear(["beaniekit-tests:beaniekit-out"], plan_result=result)
        self.assertTrue(item.exists())

    def test_deletes_only_approved_clear_items(self):
        summary = self.clear(["beaniekit-tests:beaniekit-a", "beaniekit-tests:beaniekit-b"])
        self.assertEqual(sorted(summary["deleted"]),
                         ["beaniekit-tests:beaniekit-a", "beaniekit-tests:beaniekit-b"])
        self.assertEqual(summary["skipped"], [])
        self.assertEqual(summary["failed"], [])
        self.assertGreater(summary["freed_bytes"], 0)
        self.assertFalse(self.a.exists())
        self.assertFalse(self.b.exists())
        self.assertTrue(self.keep.exists())

    def test_nothing_approved_keeps_everything(self):
        summary = self.clear([])
        self.assertEqual(summary, {"deleted": [], "skipped": [], "failed": [], "freed_bytes": 0})
        self.assertTrue(self.all_exist())

    def test_skips_item_changed_after_plan(self):
        write(self.a / "late.bin", 9000)
        summary = self.clear(["beaniekit-tests:beaniekit-a", "beaniekit-tests:beaniekit-b"])
        self.assertEqual(summary["deleted"], ["beaniekit-tests:beaniekit-b"])
        self.assertEqual(summary["skipped"], [
            {"id": "beaniekit-tests:beaniekit-a", "reason": "changed since the plan"}])
        self.assertTrue(self.a.exists())

    def test_skips_item_that_became_held(self):
        summary = self.clear(["beaniekit-tests:beaniekit-a"],
                             open_paths=[str(self.a / "data.bin")])
        self.assertEqual(summary["deleted"], [])
        self.assertEqual(summary["skipped"][0]["reason"], "changed since the plan")
        self.assertTrue(self.a.exists())

    def test_symlink_target_outside_survives(self):
        target = self.root / "precious"
        write(target / "keep.bin")
        age(target, 5)
        os.symlink(target, self.a / "link-to-dir")
        os.symlink(target / "keep.bin", self.a / "link-to-file")
        age(self.a, 5)
        result = self.plan()
        summary = self.clear(["beaniekit-tests:beaniekit-a"], plan_result=result)
        self.assertEqual(summary["deleted"], ["beaniekit-tests:beaniekit-a"])
        self.assertFalse(self.a.exists())
        self.assertTrue((target / "keep.bin").exists())

    def test_refuses_when_rmtree_is_not_symlink_safe(self):
        with mock.patch.object(shutil.rmtree, "avoids_symlink_attacks", False):
            with self.assertRaises(ValueError):
                self.clear(["beaniekit-tests:beaniekit-a"])
        self.assertTrue(self.all_exist())

    def test_permission_denied_gives_partly_deleted(self):
        locked = self.make_old(self.tmp / "beaniekit-locked", 5)
        write(locked / "sub" / "stuck.bin")
        age(locked, 5)
        result = self.plan()
        os.chmod(locked / "sub", 0o500)
        self.addCleanup(os.chmod, locked / "sub", 0o700)
        summary = self.clear(["beaniekit-tests:beaniekit-locked"], plan_result=result)
        self.assertEqual(summary["deleted"], [])
        self.assertEqual(len(summary["failed"]), 1)
        self.assertIn("partly deleted", summary["failed"][0]["reason"])
        self.assertFalse((locked / "data.bin").exists())
        self.assertTrue((locked / "sub" / "stuck.bin").exists())
        events = [(line["event"], line["id"]) for line in self.receipt()]
        self.assertEqual(events, [("deleting", "beaniekit-tests:beaniekit-locked"),
                                  ("failed", "beaniekit-tests:beaniekit-locked")])
        self.assertTrue(self.receipt()[1]["partly deleted"])

    def test_receipt_has_deleting_and_deleted_per_item(self):
        ids = ["beaniekit-tests:beaniekit-a", "beaniekit-tests:beaniekit-b"]
        self.clear(ids)
        lines = self.receipt()
        for item_id in ids:
            events = [line["event"] for line in lines if line["id"] == item_id]
            self.assertEqual(events, ["deleting", "deleted"])
        self.assertTrue(all("bytes" in line for line in lines if line["event"] == "deleted"))
        self.assertFalse(any(line["id"] == "beaniekit-tests:beaniekit-keep" for line in lines))

    def test_deleting_line_is_written_before_removal(self):
        seen = []
        real = tc.delete_item

        def spy(path):
            seen.append([line["event"] for line in self.receipt()])
            return real(path)

        with mock.patch.object(tc, "delete_item", spy):
            self.clear(["beaniekit-tests:beaniekit-a"])
        self.assertEqual(seen, [["deleting"]])

    def test_a_file_item_is_deleted(self):
        loose = write(self.tmp / "beaniekit-loose.log")
        age(loose, 5)
        result = self.plan()
        summary = self.clear(["beaniekit-tests:beaniekit-loose.log"], plan_result=result)
        self.assertEqual(summary["deleted"], ["beaniekit-tests:beaniekit-loose.log"])
        self.assertFalse(loose.exists())


if __name__ == "__main__":
    unittest.main()
