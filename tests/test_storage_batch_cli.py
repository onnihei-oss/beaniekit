import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import time
import unittest


REPO = Path(__file__).resolve().parents[1]


@unittest.skipUnless(sys.platform == "darwin", "requires macOS exclusive rename")
class StorageBatchCLITests(unittest.TestCase):
    def test_selected_duplicates_and_undo_across_processes(self):
        with tempfile.TemporaryDirectory(prefix="guardian-fixture-") as directory:
            fixture = Path(directory).resolve()
            downloads = fixture / "Downloads"
            keepers = fixture / "Keepers"
            downloads.mkdir()
            keepers.mkdir()
            keeper = keepers / "retained.bin"
            copies = [downloads / f"copy-{index}.bin" for index in range(4)]
            old = time.time() - 172800
            for path in [keeper, *copies]:
                path.write_bytes(b"fixture duplicate")
                os.utime(path, (old, old))

            def command(*args, ok=True):
                result = subprocess.run([sys.executable, "-B", REPO / "scripts/process_host.py",
                    "guardian/storage_batch_cli.py", fixture, *args],
                    capture_output=True, text=True, timeout=15)
                self.assertEqual(result.returncode == 0, ok, result.stderr or result.stdout)
                return json.loads(result.stdout)

            scan = command("scan")
            self.assertEqual(len(scan["items"]), 4)
            run = scan["run"]
            self.assertIsNone(command("history")["run"])
            everything = command("select", run, "add", "")
            self.assertEqual(everything["selected_count"], 4)
            self.assertEqual(everything["selected_bytes"], 4 * len(b"fixture duplicate"))
            self.assertEqual(everything["selected_unique"], 0)
            self.assertEqual(command("select", run, "remove", "COPY-3")["selected_count"], 3)
            self.assertEqual([item["selected"] for item in command("page", run, "0", "")["items"]],
                             [True, True, True, False])
            command("pick", run, "add", "stale-id", ok=False)
            command("apply", run, "stale-id", ok=False)
            ids = [item["id"] for item in scan["items"][:3]]
            command("apply", run)
            history = command("history")
            self.assertEqual(history["run"], run)
            self.assertEqual([item["phase"] for item in history["items"]], ["trashed"] * 3)
            self.assertEqual([path.exists() for path in copies], [False, False, False, True])
            self.assertEqual(keeper.read_bytes(), b"fixture duplicate")
            command("apply", run, *ids, ok=False)
            restored = command("undo", run, ids[0])
            self.assertEqual([item["phase"] for item in restored["items"]],
                             ["at-original", "trashed", "trashed"])
            self.assertEqual([path.exists() for path in copies], [True, False, False, True])
            command("undo", run)
            self.assertTrue(all(path.read_bytes() == b"fixture duplicate" for path in copies))
            self.assertEqual(list((fixture / "SimulatedTrash").iterdir()), [])


    def test_older_run_remains_available_after_new_cleanup(self):
        with tempfile.TemporaryDirectory(prefix="guardian-fixture-") as directory:
            fixture = Path(directory).resolve()
            downloads = fixture / "Downloads"
            downloads.mkdir()
            keepers = fixture / "Keepers"
            keepers.mkdir()
            first, second = [downloads / name for name in ("first.bin", "second.bin")]
            keeper = keepers / "retained.bin"
            old = time.time() - 172800
            for path in (keeper, first, second):
                path.write_bytes(b"fixture duplicate")
                os.utime(path, (old, old))

            def command(*args):
                return json.loads(subprocess.check_output([sys.executable, "-B",
                    REPO / "scripts/process_host.py", "guardian/storage_batch_cli.py",
                    fixture, *args], text=True, timeout=15))

            for _ in range(2):
                scan = command("scan")
                command("apply", scan["run"], scan["items"][0]["id"])

            with sqlite3.connect(fixture / "Recovery" / "journal.sqlite") as db:
                db.execute("ALTER TABLE approved DROP COLUMN created")
            newer, older = command("history")["runs"]
            self.assertIsNone(older["created"])
            self.assertEqual(older["recoverable"], 1)
            detail = command("receipt", older["run"])
            self.assertEqual(Path(detail["items"][0]["source"]), first)
            command("undo", older["run"], detail["items"][0]["id"])
            self.assertEqual(first.read_bytes(), keeper.read_bytes())
            self.assertFalse(second.exists())
            self.assertEqual(command("receipt", newer["run"])["items"][0]["phase"], "trashed")


    def test_two_thousand_selected_files_survive_a_killed_apply_and_undo_all(self):
        with tempfile.TemporaryDirectory(prefix="guardian-fixture-") as directory:
            fixture = Path(directory).resolve()
            downloads, keepers = fixture / "Downloads", fixture / "Keepers"
            downloads.mkdir()
            keepers.mkdir()
            copies = [downloads / f"copy-{index:04}.bin" for index in range(2000)]
            old = time.time() - 172800
            for path in [keepers / "keeper.bin", *copies]:
                path.write_bytes(b"fixture duplicate")
                os.utime(path, (old, old))

            def arguments(*args):
                return [sys.executable, "-B", REPO / "scripts/process_host.py",
                        "guardian/storage_batch_cli.py", fixture, *args]

            def command(*args):
                return json.loads(subprocess.check_output(arguments(*args), text=True, timeout=120))

            run = command("scan")["run"]
            self.assertEqual(command("select", run, "add", "")["selected_count"], 2000)
            page = command("page", run, "100", "")["items"]
            self.assertEqual(command("pick", run, "remove", *[item["id"] for item in page])["selected_count"], 1900)
            worker = subprocess.Popen(arguments("apply", run), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            deadline = time.time() + 120
            seen = 0
            while worker.poll() is None and time.time() < deadline:
                try:
                    seen = command("progress", run)["done"]
                except (subprocess.CalledProcessError, ValueError):
                    seen = 0
                if seen >= 200:
                    worker.kill()
                    break
                time.sleep(0.05)
            worker.wait(timeout=30)
            self.assertEqual(worker.returncode, -9, "the apply finished before it could be interrupted")
            # Every selected file is staged before any is trashed, so the kill leaves a mix of
            # staged and trashed rows; Undo must bring every one of them back.
            # A killed writer can leave a hot journal that only a normal command recovers, so the
            # interrupted state is read with receipt, as the app does on reopen.
            phases = [item["phase"] for item in command("receipt", run)["items"]]
            self.assertEqual(len(phases), 1900)
            self.assertLess(phases.count("trashed"), 1900)
            self.assertGreater(sum(not path.exists() for path in copies), 0)
            self.assertTrue(all(path.exists() for path in copies[100:200]))
            command("undo", run)
            self.assertTrue(all(path.read_bytes() == b"fixture duplicate" for path in copies))
            final = command("progress", run)
            self.assertEqual(final["total"], 1900)

    def test_scan_501_duplicates_and_approve_only_last_candidate(self):
        with tempfile.TemporaryDirectory(prefix="guardian-fixture-") as directory:
            fixture = Path(directory).resolve()
            downloads = fixture / "Downloads"
            downloads.mkdir()
            keepers = fixture / "Keepers"
            keepers.mkdir()
            copies = [downloads / f"copy-{index:03}.bin" for index in range(501)]
            keeper = keepers / "keeper.bin"
            old = time.time() - 172800
            for path in [keeper, *copies]:
                path.write_bytes(b"fixture duplicate")
                os.utime(path, (old, old))

            def command(*args):
                return json.loads(subprocess.check_output([sys.executable, "-B",
                    REPO / "scripts/process_host.py", "guardian/storage_batch_cli.py",
                    fixture, *args], text=True, timeout=15))

            abandoned = command("scan")
            scan = command("scan")
            with sqlite3.connect(fixture / "Recovery" / "journal.sqlite") as db:
                self.assertEqual(db.execute("SELECT count(*) FROM items WHERE run=?",
                                            (abandoned["run"],)).fetchone()[0], 0)
            self.assertEqual(scan["total"], 501)
            self.assertEqual(len(scan["items"]), 100)
            last = command("page", scan["run"], "500", "")["items"]
            self.assertEqual(len(last), 1)
            self.assertEqual(command("page", scan["run"], "0", "COPY-500")["items"], last)
            command("apply", scan["run"], last[0]["id"])
            self.assertFalse(copies[-1].exists())
            self.assertTrue(all(path.exists() for path in copies[:-1]))
            self.assertEqual(keeper.read_bytes(), b"fixture duplicate")
            command("undo", scan["run"])
            self.assertEqual(copies[-1].read_bytes(), keeper.read_bytes())
