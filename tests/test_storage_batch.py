from contextlib import closing
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import time
import unittest
from types import SimpleNamespace
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "guardian"))
from storage_batch import Batch

GUARDIAN = str(Path(__file__).resolve().parents[1] / "guardian")


def exit_during(root, run, action, trash=None):
    """Run one batch action in a fresh interpreter that dies right after its first mutation.

    A forked child of the test runner can crash inside SQLite on macOS, so use a new process.
    """
    code = (
        "import os, sys\n"
        "from pathlib import Path\n"
        "sys.path.insert(0, sys.argv[1])\n"
        "from storage_batch import Batch\n"
        "trash = Path(sys.argv[5]) if len(sys.argv) > 5 else None\n"
        "Batch(sys.argv[2], trash=trash).process(sys.argv[3], sys.argv[4], after_mutation=lambda: os._exit(77))\n"
        "os._exit(1)\n"
    )
    extra = [str(trash)] if trash is not None else []
    return subprocess.run([sys.executable, "-B", "-c", code, GUARDIAN, str(root), run, action, *extra],
                          timeout=60).returncode


@unittest.skipUnless(sys.platform == "darwin", "requires macOS exclusive rename")
class StorageBatchTests(unittest.TestCase):
    def setUp(self):
        fixture = tempfile.TemporaryDirectory(prefix="guardian-fixture-")
        self.addCleanup(fixture.cleanup)
        self.root = Path(fixture.name).resolve()
        self.trash = self.root / "SimulatedTrash"
        self.trash.mkdir()
        self.batch = Batch(self.root, trash=self.trash)
        self.batch.downloads.mkdir()
        self.batch.keepers.mkdir()
        self.keeper = self.batch.keepers / "keeper.dat"
        self.keeper.write_bytes(b"matching file bytes")
        self.sources = [self.batch.downloads / f"copy-{n}.dat" for n in range(4)]
        for source in self.sources:
            source.write_bytes(self.keeper.read_bytes())

    def plan(self):
        return self.batch.prepare([(source, self.keeper) for source in self.sources[:3]],
                                  now=time.time() + 86401)

    def test_reopen_restore_three_and_leave_fourth(self):
        run = self.plan()
        self.assertEqual([r["phase"] for r in self.batch.process(run, "apply")], ["staged"] * 3)
        self.assertEqual([p.exists() for p in self.sources], [False, False, False, True])
        self.assertEqual([r["phase"] for r in Batch(self.root).process(run, "restore")],
                         ["at-original"] * 3)
        self.assertTrue(all(source.read_bytes() == self.keeper.read_bytes() for source in self.sources))

    def test_changed_keeper_blocks_entire_batch(self):
        run = self.plan()
        self.keeper.write_bytes(b"new data")
        self.assertEqual([r["phase"] for r in self.batch.process(run, "apply")], ["skipped"] * 3)
        self.assertTrue(all(source.exists() for source in self.sources))

    def test_keeper_changed_after_staging_blocks_trash_dispatch(self):
        run = self.plan()
        staged = self.batch.process(run, "apply")
        self.assertEqual([row["phase"] for row in staged], ["staged"] * 3)
        original = self.keeper.read_bytes()
        self.keeper.write_bytes(b"replacement keeper contents")
        helper = self.root / "fixture-helper"
        helper.write_text(
            "#!/bin/sh\n"
            'touch "$(dirname "$0")/dispatched"\n'
            'printf "%s\\n" \'{"error":"helper was called"}\'\n'
            "exit 1\n"
        )
        helper.chmod(0o700)
        receipts = self.batch.trash_fixture(run, helper)
        self.assertFalse((self.root / "dispatched").exists())
        self.assertEqual([row["phase"] for row in receipts], ["staged"] * 3)
        for row in receipts:
            self.assertIn("retained copy", row["detail"])
            self.assertEqual(Path(row["target"]).read_bytes(), original)

    def test_exit_after_rename_reconciles_and_undo_preserves_collision(self):
        run = self.plan()
        self.assertEqual(exit_during(self.root, run, "apply"), 77)
        reopened = Batch(self.root)
        rows = reopened.process(run, "reconcile")
        self.assertEqual([r["phase"] for r in rows], ["staged", "prepared", "prepared"])
        self.sources[0].write_bytes(b"new occupant")
        self.assertEqual(reopened.process(run, "restore")[0]["phase"], "staged")
        self.assertEqual(self.sources[0].read_bytes(), b"new occupant")
        self.assertEqual(Path(rows[0]["target"]).read_bytes(), self.keeper.read_bytes())

    def test_crash_between_trashing_record_and_move_is_undone_for_every_window(self):
        """A kill after the journal says 'trashing' but before or after the rename must still undo."""
        class Crash(BaseException):
            pass

        for moves_first in (False, True):
            with self.subTest(moves_first=moves_first):
                for source in self.sources:
                    source.write_bytes(self.keeper.read_bytes())
                for leftover in self.trash.iterdir():
                    leftover.unlink()
                run = self.plan()
                self.batch.process(run, "apply")

                def helper(staged, proof):
                    if moves_first:
                        os.rename(staged, self.trash / staged.name)
                    raise Crash()

                with self.assertRaises(Crash):
                    self.batch.trash_fixture(run, helper)
                reopened = Batch(self.root, trash=self.trash)
                self.assertEqual(reopened.receipts(run)[0]["phase"], "trashing")
                reopened.process(run, "reconcile")
                reopened.process(run, "restore")
                self.assertTrue(all(source.read_bytes() == self.keeper.read_bytes()
                                    for source in self.sources[:3]))
                self.assertEqual(reopened.receipts(run)[0]["phase"], "at-original")

    def test_redirected_receipt_is_rejected_before_apply(self):
        run = self.plan()
        outside = self.root / "outside.dat"
        outside.write_bytes(b"must survive")
        from contextlib import closing
        with closing(self.batch.connect()) as database, database:
            database.execute("UPDATE items SET target=? WHERE run=? AND position=0",
                             (str(outside), run))
        with self.assertRaisesRegex(ValueError, "invalid fixture path"):
            self.batch.process(run, "apply")
        self.assertEqual(outside.read_bytes(), b"must survive")
        self.assertTrue(all(source.exists() for source in self.sources))

    def test_trash_receipt_preserves_denial_and_uncertain_result(self):
        run = self.plan()
        self.batch.process(run, "apply")
        helper = self.root / "fixture-helper"
        helper.write_text("#!/bin/sh\nprintf '%s\\n' '{\"error\":\"fixture denial\"}'\nexit 1\n")
        helper.chmod(0o700)
        cancelled = self.batch.trash_fixture(run, helper, interrupted=lambda: True)
        self.assertTrue(all(row["phase"] == "staged" and not row["detail"] for row in cancelled))
        denied = self.batch.trash_fixture(run, helper)
        self.assertEqual([row["phase"] for row in denied], ["staged"] * 3)
        self.assertTrue(all(row["detail"] == "fixture denial" for row in denied))

        # Simulate a helper that moves each item, then loses one acknowledgement.
        helper.write_text(
            "#!/usr/bin/python3\n"
            "import json, os, sys\n"
            "path = json.load(sys.stdin)['path']\n"
            "target = os.path.join(os.path.dirname(os.path.dirname(path)), "
            "'SimulatedTrash', os.path.basename(path))\n"
            "os.rename(path, target)\n"
            "if path.endswith('-0'): sys.exit(1)\n"
            "print(json.dumps({'trash_path': target}))\n"
        )
        reopened = Batch(self.root, trash=self.trash)
        results = reopened.trash_fixture(run, helper)
        self.assertEqual([row["phase"] for row in results], ["trashing", "trashed", "trashed"])
        self.assertEqual(reopened.trash_fixture(run, helper), results)
        self.assertTrue(Path(results[1]["trash_path"]).read_bytes() == self.keeper.read_bytes())
        self.assertIsNone(results[0]["trash_path"])

        displaced = self.root / "DisplacedTrash"
        self.trash.rename(displaced)
        self.trash.mkdir()
        blocked = reopened.process(run, "restore")
        self.assertIn("outside its recorded directory", blocked[1]["detail"])
        self.assertFalse(self.sources[1].exists())
        self.trash.rmdir()
        displaced.rename(self.trash)

        # Same name and bytes alone cannot establish the lost move.
        candidate = self.trash / Path(results[0]["target"]).name
        held = self.trash / "held-original"
        candidate.rename(held)
        candidate.write_bytes(self.keeper.read_bytes())
        self.assertEqual(reopened.process(run, "reconcile")[0]["phase"], "trashing")
        candidate.unlink()
        held.rename(candidate)
        self.sources[1].write_bytes(b"new occupant")
        self.assertEqual(exit_during(self.root, run, "restore", self.trash), 77)
        reopened = Batch(self.root, trash=self.trash)
        self.assertEqual([row["phase"] for row in reopened.process(run, "reconcile")],
                         ["trashed", "trashed", "at-original"])
        self.assertEqual(self.sources[1].read_bytes(), b"new occupant")
        self.assertEqual(self.sources[2].read_bytes(), self.keeper.read_bytes())
        self.assertEqual(self.sources[3].read_bytes(), self.keeper.read_bytes())
        self.sources[1].rename(self.batch.downloads / "new occupant.dat")
        self.assertEqual([row["phase"] for row in reopened.process(run, "restore")],
                         ["at-original"] * 3)
        self.assertEqual(self.sources[1].read_bytes(), self.keeper.read_bytes())

    def test_legacy_trash_detail_does_not_authorize_undo(self):
        run = self.plan()
        staged = self.batch.process(run, "apply")
        with sqlite3.connect(self.batch.path) as database:
            database.execute("ALTER TABLE items DROP COLUMN trash_path")
            database.execute("ALTER TABLE items DROP COLUMN trash_directory")
            database.execute("UPDATE items SET phase='trashed', detail=? WHERE run=? AND position=0",
                             (str(staged[0]["target"]), run))
        reopened = Batch(self.root, trash=self.trash)
        row = reopened.process(run, "restore")[0]
        self.assertEqual(row["phase"], "trashed")
        self.assertIsNone(row["trash_path"])
        self.assertIn("no verified Trash receipt", row["detail"])
        self.assertFalse(self.sources[0].exists())
        self.assertEqual(Path(row["target"]).read_bytes(), self.keeper.read_bytes())


    def test_native_receipt_uses_returned_name_and_preserves_unknown_result(self):
        trash = self.root / ".Trash"
        trash.mkdir()
        helper = self.root / "native-fixture-helper"
        helper.write_text(
            "#!/usr/bin/python3\n"
            "import json, sys\n"
            "from pathlib import Path\n"
            "request = json.load(sys.stdin)\n"
            "source = Path(request['path'])\n"
            "trash = source.parents[1] / '.Trash'\n"
            "info = trash.stat()\n"
            "pin = dict(path=str(trash), device=info.st_dev, inode=info.st_ino)\n"
            "if request['action'] == 'preflight':\n"
            "    print(json.dumps({'directory': pin}))\n"
            "    sys.exit()\n"
            "assert request['expectedTrash'] == pin\n"
            "target = trash / (source.name + '-renamed')\n"
            "source.rename(target)\n"
            "if source.name.endswith('-1'): sys.exit(2)\n"
            "print(json.dumps({'directory': pin, 'trash_path': str(target)}))\n"
        )
        helper.chmod(0o700)
        with patch("storage_batch.pwd.getpwuid", return_value=SimpleNamespace(pw_dir=str(self.root))):
            native = Batch(self.root, native_helper=helper)
            run = native.prepare([(source, self.keeper) for source in self.sources[:2]],
                                 now=time.time() + 86401)
            native.process(run, "apply")
            receipts = native.trash_fixture(run, None)
            self.assertEqual([row["phase"] for row in receipts], ["trashed", "trashing"])
            self.assertTrue(Path(receipts[0]["trash_path"]).name.endswith("-renamed"))
            self.assertEqual(json.loads(receipts[0]["trash_directory"]),
                             [trash.stat().st_dev, trash.stat().st_ino])
            native = Batch(self.root, native_helper=helper)
            native.process(run, "reconcile")
            self.sources[0].write_bytes(b"new occupant")
            self.assertEqual(native.process(run, "restore")[0]["phase"], "trashed")
            self.assertEqual(self.sources[0].read_bytes(), b"new occupant")
            self.sources[0].rename(self.root / "new occupant")
            self.assertEqual([row["phase"] for row in native.process(run, "restore")],
                             ["at-original", "trashing"])
            self.assertEqual(self.sources[0].read_bytes(), self.keeper.read_bytes())
            self.assertFalse(self.sources[1].exists())
            self.assertEqual(len(list(trash.iterdir())), 1)

    def test_home_scope_keeps_journal_outside_downloads_and_restores_after_reopen(self):
        home = self.root / "home"
        trash = home / ".Trash"
        documents, code = home / "Documents", home / "Code/project"
        for folder in (trash, home / "Downloads", documents, code):
            folder.mkdir(parents=True)
        helper = self.root / "native-fixture-helper"
        helper.write_text(
            "#!/usr/bin/python3\n"
            "import json, sys\n"
            "from pathlib import Path\n"
            "request = json.load(sys.stdin)\n"
            "source = Path(request['path'])\n"
            f"trash = Path({str(trash)!r})\n"
            "info = trash.stat()\n"
            "pin = dict(path=str(trash), device=info.st_dev, inode=info.st_ino)\n"
            "if request['action'] == 'preflight':\n"
            "    print(json.dumps({'directory': pin}))\n"
            "    sys.exit()\n"
            "target = trash / source.name\n"
            "source.rename(target)\n"
            "print(json.dumps({'directory': pin, 'trash_path': str(target)}))\n"
        )
        helper.chmod(0o700)
        data = b"home scope duplicate"
        keeper, other = documents / "kept.pdf", code / "kept.pdf"
        sources = [home / "Downloads" / name for name in ("a.pdf", "b.pdf", "unselected.pdf")]
        for path in (keeper, other, *sources):
            path.write_bytes(data)
        later = time.time() + 86401
        with patch("storage_batch.pwd.getpwuid", return_value=SimpleNamespace(pw_dir=str(home))):
            with self.assertRaisesRegex(ValueError, "home scope"):
                Batch(home=self.root, native_helper=helper)
            with self.assertRaisesRegex(ValueError, "home scope"):
                Batch(home=home)
            for bad in (home, home / "Downloads", home / "Library", documents / "missing"):
                with self.assertRaises((ValueError, OSError)):
                    Batch(home=home, native_helper=helper, keeper_roots=[bad])
            batch = Batch(home=home, native_helper=helper, keeper_roots=[documents, home / "Code"])
            self.assertEqual(batch.recovery, home / Batch.HOME_RECOVERY)
            with self.assertRaisesRegex(ValueError, "outside its approved folders"):
                batch.prepare([(sources[0], sources[2])], now=later)
            nested = home / "Downloads/folder/nested.pdf"
            nested.parent.mkdir()
            nested.write_bytes(data)
            with self.assertRaisesRegex(ValueError, "outside the folders selected"):
                batch.prepare([(nested, keeper)], now=later)
            self.assertIsNone(batch.prepare([(nested, keeper)], now=later, inventory=True))
            run = batch.prepare([(nested, keeper), (sources[0], keeper), (sources[1], other)],
                                now=later, inventory=True)
            self.assertEqual(batch.left_out, 1)
            staged = batch.process(run, "apply")
            self.assertEqual([Path(row["target"]).name for row in staged], ["a.pdf", "b.pdf"])
            self.assertEqual(Path(staged[0]["target"]).parent.parent, batch.recovery)
            other.write_bytes(b"keeper edited after approval")
            receipts = batch.trash_fixture(run, None)
            self.assertEqual([row["phase"] for row in receipts], ["trashed", "staged"])
            self.assertIn("retained copy", receipts[1]["detail"])
            self.assertEqual(Path(receipts[0]["trash_path"]).parent, trash)
            self.assertTrue(sources[2].exists() and keeper.read_bytes() == data)

            # A reopened app does not know the earlier keeper folders; the receipt carries them.
            reopened = Batch(home=home, native_helper=helper)
            self.assertEqual([row["phase"] for row in reopened.process(run, "restore")],
                             ["at-original", "at-original"])
            self.assertTrue(all(source.read_bytes() == data for source in sources))
            self.assertEqual(list(trash.iterdir()), [])
            self.assertEqual(sorted(path.name for path in batch.recovery.iterdir()),
                             ["batch.lock", "native.sqlite"])

            with closing(reopened.connect()) as database, database:
                database.execute("UPDATE items SET keeper_root=? WHERE run=?", (str(home / "Downloads"), run))
            with self.assertRaisesRegex(ValueError, "invalid fixture path"):
                reopened.process(run, "reconcile")

    def test_files_without_a_retained_copy_use_selected_folders_and_undo(self):
        home = self.root / "home"
        trash = home / ".Trash"
        recordings, exports = home / "Movies/Captures", home / "Code/game/review exports"
        for folder in (trash, home / "Downloads", recordings, exports):
            folder.mkdir(parents=True)
        helper = self.root / "native-fixture-helper"
        helper.write_text(
            "#!/usr/bin/python3\n"
            "import json, sys\n"
            "from pathlib import Path\n"
            "request = json.load(sys.stdin)\n"
            "source = Path(request['path'])\n"
            f"trash = Path({str(trash)!r})\n"
            "info = trash.stat()\n"
            "pin = dict(path=str(trash), device=info.st_dev, inode=info.st_ino)\n"
            "if request['action'] == 'preflight':\n"
            "    print(json.dumps({'directory': pin}))\n"
            "    sys.exit()\n"
            "target = trash / source.name\n"
            "source.rename(target)\n"
            "print(json.dumps({'directory': pin, 'trash_path': str(target)}))\n"
        )
        helper.chmod(0o700)
        picked = home / "Code/graybox/artifacts/graybox"
        picked.mkdir(parents=True)
        take = picked / "take.avi"
        take.write_bytes(b"review take")
        clip, export = recordings / "run.mov", exports / "shot.png"
        installer, nested = home / "Downloads/tool.dmg", home / "Downloads/folder/inner.zip"
        nested.parent.mkdir()
        for path in (clip, export, installer, nested):
            path.write_bytes(path.name.encode() * 9)
        later = time.time() + 86401
        with patch("storage_batch.pwd.getpwuid", return_value=SimpleNamespace(pw_dir=str(home))):
            for bad in (home, home / "Library", home / Batch.HOME_RECOVERY):
                with self.assertRaises((ValueError, OSError)):
                    Batch(home=home, native_helper=helper, source_roots=[bad])
            batch = Batch(home=home, native_helper=helper, source_roots=[recordings, home / "Code"])
            outside = home / "Movies/keep.mov"
            outside.write_bytes(b"not selected folder")
            for entry in ((outside, None, "recording"), (nested, None, "archive"),
                          (clip, None, "duplicate"), (clip, export, "recording")):
                with self.assertRaises(ValueError):
                    batch.prepare([entry], now=later)
            with self.assertRaisesRegex(ValueError, "too recent"):
                batch.prepare([(clip, None, "recording")])
            # Review output in any project goes to Trash and comes back with Undo.
            review_run = batch.prepare([(take, None, "review-media")], now=later)
            batch.process(review_run, "apply")
            self.assertEqual(batch.trash_fixture(review_run, None)[0]["phase"], "trashed")
            self.assertFalse(take.exists())
            self.assertEqual(batch.process(review_run, "reconcile")[0]["phase"], "trashed")
            self.assertEqual(batch.process(review_run, "restore")[0]["phase"], "at-original")
            self.assertEqual(take.read_bytes(), b"review take")
            run = batch.prepare([(clip, None, "recording"), (export, None, "review-media"),
                                 (installer, None, "installer")], now=later)
            self.assertEqual(json.loads(batch.receipts(run)[0]["source_proof"])[4:], [None, None])
            export.write_bytes(b"edited after the review")
            batch.process(run, "apply")
            receipts = batch.trash_fixture(run, None)
            self.assertEqual([row["phase"] for row in receipts], ["trashed", "skipped", "trashed"])
            self.assertEqual(sorted(path.name for path in trash.iterdir()), ["run.mov", "tool.dmg"])
            self.assertEqual(export.read_bytes(), b"edited after the review")

            reopened = Batch(home=home, native_helper=helper)
            self.assertEqual([row["phase"] for row in reopened.process(run, "restore")],
                             ["at-original", "skipped", "at-original"])
            self.assertEqual(clip.read_bytes(), b"run.mov" * 9)
            self.assertEqual(installer.read_bytes(), b"tool.dmg" * 9)
            self.assertEqual(list(trash.iterdir()), [])
            with closing(reopened.connect()) as database, database:
                database.execute("UPDATE items SET source_root=? WHERE run=? AND position=0",
                                 (str(home / "Library"), run))
            with self.assertRaisesRegex(ValueError, "invalid fixture path"):
                reopened.process(run, "reconcile")
