"""Disposable fixtures for the document move and its recovery journal."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "guardian"))
import storage_move as moves


@unittest.skipUnless(sys.platform == "darwin", "requires macOS exclusive rename")
class StorageMoveTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.home = Path(directory.name).resolve()
        self.source = self.home / "Downloads/sample CV.pdf"
        self.target = self.home / "Documents/CV ja työhakemukset/sample CV.pdf"
        self.source.parent.mkdir()
        self.target.parent.mkdir(parents=True)
        self.source.write_bytes(b"test CV")
        self.journal = self.home / "Recovery/moves.sqlite"

    def move(self, **kwargs):
        identity = list(moves.File.read(self.source).identity)
        with patch.object(moves.File, "fresh", return_value=False):
            return moves.operate(self.home, self.journal, "move", self.source, self.target, identity, **kwargs)

    def open(self, command="status"):
        return moves.operate(self.home, self.journal, command)

    def test_move_undo_after_reopening_database(self):
        self.assertTrue(self.move()["can_undo"])
        self.assertTrue(self.open()["can_undo"])
        self.assertFalse(self.source.exists())
        self.assertFalse(self.open("undo")["can_undo"])
        self.assertEqual(self.source.read_bytes(), b"test CV")
        self.assertFalse(self.target.exists())
        self.assertFalse(self.open()["can_undo"])

    def test_earlier_document_move_can_be_undone_from_history(self):
        self.move()
        first_source, first_target = self.source, self.target
        self.source = self.source.with_name("second CV.pdf")
        self.target = self.target.with_name("second CV.pdf")
        self.source.write_bytes(b"second document")
        self.move()
        newer, older = self.open("history")["history"]
        self.assertEqual(older["source"], str(first_source))
        self.assertTrue(older["can_undo"])
        moves.operate(self.home, self.journal, "undo", move_id=older["id"])
        self.assertEqual(first_source.read_bytes(), b"test CV")
        self.assertFalse(first_target.exists())
        self.assertEqual(self.target.read_bytes(), b"second document")
        self.assertEqual(self.open("history")["history"], [newer])

    def test_reviewed_rename_shares_reopen_and_undo(self):
        identity = list(moves.File.read(self.source).identity)
        renamed = self.source.with_name("Updated CV.pdf")
        with patch.object(moves.File, "fresh", return_value=False):
            for refused in (self.source.with_name("SAMPLE CV.pdf"), self.source.with_suffix(".txt")):
                with self.assertRaises(ValueError):
                    moves.operate(self.home, self.journal, "rename", self.source, refused, identity)
            renamed.write_bytes(b"new occupant")
            with self.assertRaisesRegex(ValueError, "destination already exists"):
                moves.operate(self.home, self.journal, "rename", self.source, renamed, identity)
            renamed.rename(self.home / "occupant.pdf")
            moves.operate(self.home, self.journal, "rename", self.source, renamed, identity)
        self.assertEqual(renamed.read_bytes(), b"test CV")
        self.assertFalse(self.source.exists())
        self.assertTrue(self.open()["can_undo"])
        self.open("undo")
        self.assertEqual(self.source.read_bytes(), b"test CV")
        self.assertFalse(renamed.exists())
        self.assertEqual((self.home / "occupant.pdf").read_bytes(), b"new occupant")

    def test_explicit_destination_creation_and_undo_keeps_added_file(self):
        self.target.parent.rmdir()
        identity = list(moves.File.read(self.source).identity)
        with patch.object(moves.File, "fresh", return_value=False):
            with self.assertRaises((ValueError, FileNotFoundError)):
                moves.operate(self.home, self.journal, "move", self.source, self.target, identity)
            self.assertFalse(self.target.parent.exists())
            moves.operate(self.home, self.journal, "move-create", self.source, self.target, identity)
        added = self.target.with_name("Keep me.pdf")
        added.write_bytes(b"new material")
        self.open("undo")
        self.assertEqual(self.source.read_bytes(), b"test CV")
        self.assertEqual(added.read_bytes(), b"new material")
        self.assertFalse(self.target.exists())

    def test_collision_after_journal_commit(self):
        def collision():
            self.target.write_bytes(b"new destination")
        with self.assertRaises(FileExistsError):
            self.move(before_rename=collision)
        self.assertEqual(self.target.read_bytes(), b"new destination")
        self.assertEqual(self.source.read_bytes(), b"test CV")
        self.assertFalse(self.open()["can_undo"])

    def test_interruption_after_rename_before_journal_update(self):
        rename = moves.rename
        def interrupted(*args):
            rename(*args)
            raise RuntimeError("simulated interruption")
        with patch.object(moves, "rename", interrupted), self.assertRaises(RuntimeError):
            self.move()
        self.assertTrue(self.open()["can_undo"])
        self.open("undo")
        self.assertEqual(self.source.read_bytes(), b"test CV")

    def test_interruption_before_rename_can_retry(self):
        def stop():
            raise RuntimeError("simulated interruption")
        with self.assertRaises(RuntimeError):
            self.move(before_rename=stop)
        self.assertFalse(self.open()["can_undo"])
        self.assertTrue(self.move()["can_undo"])

    def test_undo_conflict_preserves_both_files(self):
        self.move()
        self.source.write_bytes(b"new original")
        self.assertFalse(self.open()["can_undo"])
        self.open("undo")
        self.assertEqual(self.source.read_bytes(), b"new original")
        self.assertEqual(self.target.read_bytes(), b"test CV")

    def test_process_exit_after_rename_can_recover(self):
        # A forked child of the test runner can crash inside SQLite on macOS, so use a new process.
        code = (
            "import json, os, sys\n"
            "from pathlib import Path\n"
            "sys.path.insert(0, sys.argv[1])\n"
            "import storage_move as moves\n"
            "home, journal, source, target = map(Path, sys.argv[2:6])\n"
            "rename = moves.rename\n"
            "def exit_after_rename(*args, **kwargs):\n"
            "    rename(*args, **kwargs)\n"
            "    os._exit(77)\n"
            "moves.rename = exit_after_rename\n"
            "moves.File.fresh = lambda self, now: False\n"
            "moves.operate(home, journal, 'move', source, target, list(moves.File.read(source).identity))\n"
            "os._exit(1)\n"
        )
        guardian = str(Path(__file__).resolve().parents[1] / "guardian")
        status = subprocess.run([sys.executable, "-B", "-c", code, guardian, str(self.home),
                                 str(self.journal), str(self.source), str(self.target)], timeout=60).returncode
        self.assertEqual(status, 77)
        self.assertTrue(self.open()["can_undo"])
        self.open("undo")
        self.assertEqual(self.source.read_bytes(), b"test CV")
