"""Batch recovery for individually reviewed loose download duplicates.

Two scopes share one journal and one set of checks. The fixture scope is a disposable
guardian-fixture-* folder. The home scope covers the user's own folders, keeps its journal
and staging folder in Application Support and always uses the native Trash helper. The app opens
it through `storage_batch_cli.py --home`, only for the kinds the owner approved (AGENTS.md rule 4
and the 2026-11-22 entries in docs/DECISIONS_AND_OPEN_QUESTIONS.md). Nothing is deleted permanently.

The staging directory stays on the source volume. This adapter records movement
out of Downloads and does not claim that storage has been reclaimed.
"""
from contextlib import closing
import fcntl
import json
import os
import re
import pwd
from pathlib import Path
import sqlite3
import stat
import subprocess
import time
import uuid

from storage_move import evidence, matches, rename, snapshot, state
from storage_review import skip_directory, stable_copy, usable_root


def checked_file(path, root):
    device = root.stat().st_dev
    if (not path.is_relative_to(root) or path == root
            or any(not usable_root(parent, device)
                   for parent in path.parents if parent.is_relative_to(root))):
        raise ValueError("The file is outside its approved physical folder.")
    file = snapshot(path)
    if not file.unchanged() or file.dev != device:
        raise ValueError("The file was redirected or changed.")
    return file


class Batch:
    """Exclusive staging with restart-safe receipts."""

    HOME_RECOVERY = "Library/Application Support/BeanieKit/StorageReview/Recovery"

    def __init__(self, fixture=None, *, trash=None, native_helper=None, home=None, keeper_roots=(),
                 source_roots=()):
        self.native_helper = native_helper
        if home is not None:
            self.root = Path(home).resolve(strict=True)
            account = Path(pwd.getpwuid(os.getuid()).pw_dir).resolve()
            if fixture is not None or trash is not None or native_helper is None or self.root != account:
                raise ValueError("The home scope needs the signed-in home folder and the native Trash helper.")
            self.downloads = self.root / "Downloads"
            self.recovery = self.root / self.HOME_RECOVERY
            self.keeper_roots = [Path(root) for root in keeper_roots]
            device = self.root.stat().st_dev
            for index, root in enumerate(self.keeper_roots):
                others = [self.downloads, self.recovery, *self.keeper_roots[:index]]
                if (not root.is_relative_to(self.root) or root == self.root
                        or any(skip_directory(parent) for parent in root.parents
                               if parent.is_relative_to(self.root) and parent != self.root)
                        or not usable_root(root, device)
                        or any(root.is_relative_to(other) or other.is_relative_to(root) for other in others)):
                    raise ValueError("A retained-copy folder is protected, overlapping or outside the home folder.")
            # Files without a retained copy may also come from other owner-selected folders.
            self.source_roots = [self.downloads]
            for root in map(Path, source_roots):
                if (not root.is_relative_to(self.root) or root == self.root
                        or any(skip_directory(parent) for parent in root.parents
                               if parent.is_relative_to(self.root) and parent != self.root)
                        or not usable_root(root, device)
                        or root.is_relative_to(self.recovery) or self.recovery.is_relative_to(root)):
                    raise ValueError("A cleanup folder is protected or outside the home folder.")
                if root not in self.source_roots:
                    self.source_roots.append(root)
            self.recovery.mkdir(mode=0o700, parents=True, exist_ok=True)
            os.chmod(self.recovery, 0o700, follow_symlinks=False)
        else:
            self.root = Path(fixture).resolve(strict=True)
            if not self.root.name.startswith("guardian-fixture-"):
                raise ValueError("A dedicated Guardian test fixture is required.")
            self.downloads = self.root / "Downloads"
            self.keepers = self.root / "Keepers"
            self.recovery = self.root / "Recovery"
            self.keeper_roots = [self.keepers]
            self.source_roots = [self.downloads]
        self.home_scope = home is not None
        self.trash = Path(trash) if trash is not None else None
        if native_helper is not None:
            self.trash = Path(pwd.getpwuid(os.getuid()).pw_dir).resolve() / ".Trash"
        if native_helper is None and self.trash is not None and self.trash != self.root / "SimulatedTrash":
            raise ValueError("The simulated Trash is outside its approved location.")
        if not self.recovery.exists():
            self.recovery.mkdir(mode=0o700, exist_ok=True)
        if not usable_root(self.recovery, self.root.stat().st_dev):
            raise ValueError("The recovery folder is unavailable.")
        self.path = self.recovery / ("native.sqlite" if native_helper else "journal.sqlite")
        if self.path.is_symlink():
            raise ValueError("The recovery journal was redirected.")

    def connect(self):
        db = sqlite3.connect(self.path)
        db.row_factory = sqlite3.Row
        db.execute("PRAGMA synchronous=FULL")
        db.execute("PRAGMA fullfsync=ON")
        db.execute("""CREATE TABLE IF NOT EXISTS items (
            run TEXT, position INTEGER, source TEXT, keeper TEXT, target TEXT,
            source_proof TEXT, keeper_proof TEXT, phase TEXT, detail TEXT DEFAULT '',
            trash_path TEXT, trash_directory TEXT, keeper_root TEXT,
            kind TEXT DEFAULT 'duplicate', source_root TEXT,
            PRIMARY KEY(run, position))""")
        with db:
            db.execute("BEGIN IMMEDIATE")
            columns = {column["name"] for column in db.execute("PRAGMA table_info(items)")}
            if "trash_path" not in columns:
                db.execute("ALTER TABLE items ADD COLUMN trash_path TEXT")
                db.execute("ALTER TABLE items ADD COLUMN trash_directory TEXT")
            if "keeper_root" not in columns:
                db.execute("ALTER TABLE items ADD COLUMN keeper_root TEXT")
            if "kind" not in columns:
                db.execute("ALTER TABLE items ADD COLUMN kind TEXT DEFAULT 'duplicate'")
                db.execute("ALTER TABLE items ADD COLUMN source_root TEXT")
        return db

    def staged_path(self, run, position, source):
        # In the home scope each item gets its own folder so it keeps its filename in Trash.
        slot = self.recovery / f"{run}-{position}"
        return slot / source.name if self.home_scope else slot

    def keeper_root(self, keeper, recorded=None):
        """The approved folder holding a retained copy. A receipt's recorded folder must still be valid."""
        if recorded is not None:
            root = Path(recorded)
            if (not self.home_scope or ".." in root.parts or not root.is_relative_to(self.root)
                    or root == self.root or any(root.is_relative_to(other) or other.is_relative_to(root)
                                                for other in (self.downloads, self.recovery))):
                raise ValueError("The batch receipt contains an invalid retained-copy folder.")
            roots = [root]
        else:
            roots = self.keeper_roots
        for root in roots:
            if keeper.is_relative_to(root) and keeper != root and ".." not in keeper.parts:
                return root
        raise ValueError("The retained copy is outside its approved folders.")

    def source_root(self, source, recorded=None):
        """The approved folder a file is cleaned up from. Downloads only gives up its loose files."""
        if recorded is not None:
            root = Path(recorded)
            if (not self.home_scope or ".." in root.parts or not root.is_relative_to(self.root)
                    or root == self.root or root.is_relative_to(self.recovery)
                    or self.recovery.is_relative_to(root)):
                raise ValueError("The batch receipt contains an invalid cleanup folder.")
            roots = [root]
        else:
            roots = self.source_roots
        for root in roots:
            if (source.is_relative_to(root) and source != root and ".." not in source.parts
                    and (root != self.downloads or source.parent == root)):
                return root
        raise ValueError("The file is outside the folders selected for cleanup.")

    def prepare(self, pairs, *, now=None, inventory=False):
        """Record reviewed candidates. Each entry is (source, keeper) for a duplicate, or
        (source, None, kind) for a file that is removed without a retained copy."""
        if not pairs or (not inventory and len(pairs) > 500) or len({entry[0] for entry in pairs}) != len(pairs):
            raise ValueError("Select between 1 and 500 unique source files.")
        now = time.time() if now is None else now
        run = uuid.uuid4().hex
        rows = []
        self.left_out = 0  # Home scans drop an entry that fails a check instead of failing the scan.
        for source, keeper, *rest in pairs:
            position = len(rows)
            kind = rest[0] if rest else "duplicate"
            try:
                if (keeper is None) == (kind == "duplicate") or not re.fullmatch(r"[a-z-]{1,32}", kind):
                    raise ValueError("A duplicate needs a retained copy; other files must not name one.")
                found_in = self.source_root(source)
                original = checked_file(source, found_in)
                if original.fresh(now):
                    raise ValueError("The file is too recent to clean up.")
                if keeper is None:
                    kept_in, retained_proof = None, None
                    original_proof = evidence(original, hashed=False)
                else:
                    kept_in = self.keeper_root(keeper)
                    retained = checked_file(keeper, kept_in)
                    if (source.parent != self.downloads or not stable_copy(retained, kept_in)
                            or (original.dev, original.inode) == (retained.dev, retained.inode)):
                        raise ValueError("The selection does not have an eligible retained copy.")
                    original_proof, retained_proof = evidence(original), evidence(retained)
                    if (original_proof[2], *original_proof[4:]) != (retained_proof[2], *retained_proof[4:]):
                        raise ValueError("The retained copy has different content.")
            except (OSError, ValueError):
                if not (inventory and self.home_scope):
                    raise
                self.left_out += 1
                continue
            target = self.staged_path(run, position, source)
            rows.append((run, position, str(source), None if keeper is None else str(keeper), str(target),
                         json.dumps(original_proof), None if keeper is None else json.dumps(retained_proof),
                         "prepared", str(kept_in) if self.home_scope and keeper is not None else None,
                         kind, str(found_in) if self.home_scope else None))
        if not rows:
            return None
        with closing(self.connect()) as db, db:
            db.executemany("""INSERT INTO items
                (run,position,source,keeper,target,source_proof,keeper_proof,phase,keeper_root,kind,source_root)
                VALUES (?,?,?,?,?,?,?,?,?,?,?)""", rows)
        return run

    def receipts(self, run):
        with closing(self.connect()) as db:
            return [dict(row) for row in db.execute(
                "SELECT * FROM items WHERE run=? ORDER BY position", (run,))]

    def update(self, db, row, phase, detail=""):
        with db:
            db.execute("UPDATE items SET phase=?, detail=? WHERE run=? AND position=?",
                       (phase, detail, row["run"], row["position"]))

    def process(self, run, action, *, positions=None, interrupted=lambda: False, after_mutation=lambda: None):
        if action not in {"apply", "restore", "reconcile"}:
            raise ValueError("Unknown batch action.")
        lock = self.recovery / "batch.lock"
        with os.fdopen(os.open(lock, os.O_CREAT | os.O_NOFOLLOW | os.O_RDWR, 0o600)) as stream:
            fcntl.flock(stream, fcntl.LOCK_EX)
            with closing(self.connect()) as db:
                for row in self.receipts(run):
                    if interrupted():
                        break
                    if positions is None or row["position"] in positions:
                        self.process_item(db, row, action, after_mutation)
        return self.receipts(run)

    def trash_fixture(self, run, helper, *, interrupted=lambda: False):
        """Dispatch already staged fixtures and persist the platform receipt."""
        if not re.fullmatch(r"[0-9a-f]{32}", run):
            raise ValueError("Invalid fixture run.")
        lock = self.recovery / "batch.lock"
        with os.fdopen(os.open(lock, os.O_CREAT | os.O_NOFOLLOW | os.O_RDWR, 0o600)) as stream:
            fcntl.flock(stream, fcntl.LOCK_EX)
            with closing(self.connect()) as db:
                for row in self.receipts(run):
                    if interrupted():
                        break
                    if row["phase"] != "staged":
                        continue
                    try:
                        _, keeper, staged, kept_in, _ = self.receipt_paths(row)
                        directory = self.trash_identity()
                        proof = json.loads(row["source_proof"])
                        file = checked_file(staged, self.recovery)
                        if not matches(file, proof):
                            raise ValueError("The staged fixture changed.")
                        if self.native_helper is not None:
                            pin = self.native_request(file, "preflight")["directory"]
                            if pin != self.native_pin(directory):
                                raise ValueError("Native Trash preflight returned a different directory.")
                    except (OSError, ValueError, TypeError, KeyError, subprocess.TimeoutExpired) as error:
                        self.update(db, row, "staged", str(error))
                        continue
                    try:
                        if (keeper is not None and evidence(checked_file(keeper, kept_in))
                                != json.loads(row["keeper_proof"])):
                            raise ValueError("File identity or content changed.")
                    except (OSError, ValueError) as error:
                        self.update(db, row, "staged", f"The retained copy failed verification. {error}")
                        continue
                    with db:
                        db.execute("""UPDATE items SET phase='trashing', detail='', trash_directory=?
                            WHERE run=? AND position=?""", (json.dumps(directory), run, row["position"]))
                    try:
                        if self.native_helper is not None:
                            reply = self.native_request(file, "trash", expectedTrash=pin)
                            if reply.get("directory") != pin:
                                raise ValueError("The Trash helper returned a different directory.")
                        elif callable(helper):
                            reply = {"trash_path": helper(staged, proof)}
                        else:
                            result = subprocess.run([str(helper)],
                                input=json.dumps({"path": str(staged), "identity": list(file.identity)}) + "\n",
                                capture_output=True, text=True, timeout=30)
                            reply = json.loads(result.stdout)
                            if not isinstance(reply, dict):
                                raise ValueError("The Trash helper returned an invalid receipt.")
                            if result.returncode != 0:
                                raise ValueError(reply.get("error", "The Trash helper failed."))
                        target = self.trash_location(reply["trash_path"], directory)
                        if os.path.lexists(staged) or not matches(snapshot(target), proof):
                            raise ValueError("The Trash location could not be verified.")
                    except (OSError, ValueError, TypeError, KeyError, subprocess.TimeoutExpired) as error:
                        # Failure with the original still staged is safe to review and retry.
                        # If the original vanished, never infer success or redispatch.
                        try:
                            retained = matches(checked_file(staged, self.recovery), proof)
                        except (OSError, ValueError):
                            retained = False
                        self.update(db, row, "staged" if retained else "trashing", str(error))
                    else:
                        with db:
                            db.execute("""UPDATE items SET phase='trashed', detail='',
                                trash_path=?, trash_directory=? WHERE run=? AND position=?""",
                                (str(target), json.dumps(directory), run, row["position"]))
                        self.tidy(staged)
        return self.receipts(run)

    def tidy(self, staged):
        """Drop an item's own staging folder once it is empty. Never removes content."""
        if self.home_scope:
            try:
                staged.parent.rmdir()
            except OSError:
                pass

    def native_pin(self, directory):
        return dict(path=str(self.trash), device=directory[0], inode=directory[1])

    def native_request(self, file, action, **details):
        request = dict(action=action, path=str(file.path), identity=list(file.identity), **details)
        result = subprocess.run([str(self.native_helper)], input=json.dumps(request) + "\n",
                                capture_output=True, text=True, timeout=30)
        reply = json.loads(result.stdout)
        if not isinstance(reply, dict):
            raise ValueError("The native helper returned an invalid receipt.")
        if result.returncode:
            raise ValueError(str(reply.get("error", "The native Trash helper failed.")))
        return reply

    def trash_identity(self):
        if self.trash is None:
            raise ValueError("No Trash directory is configured.")
        device = self.root.stat().st_dev
        if self.native_helper is not None:
            info = self.trash.lstat()
            if (not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid()
                    or info.st_dev != device or self.trash.resolve(strict=True) != self.trash):
                raise ValueError("The approved native Trash is unavailable.")
        else:
            if not usable_root(self.trash, device):
                raise ValueError("The approved simulated Trash is unavailable.")
            info = self.trash.lstat()
        return [info.st_dev, info.st_ino]

    def trash_location(self, value, directory):
        path = Path(value)
        if (path.parent != self.trash or path.name == ".." or
                self.trash_identity() != directory):
            raise ValueError("The Trash item is outside its recorded directory.")
        return path

    def receipt_paths(self, row):
        source, target = Path(row["source"]), Path(row["target"])
        keeper = None if row["keeper"] is None else Path(row["keeper"])
        run, position = row["run"], row["position"]
        invalid = ValueError("The batch receipt contains an invalid fixture path.")
        if (not re.fullmatch(r"[0-9a-f]{32}", run) or position < 0 or source.name == ".."
                or target != self.staged_path(run, position, source)
                or (keeper is None) == (row["kind"] == "duplicate")
                or (keeper is not None and (row["keeper_root"] is None) == self.home_scope)
                or (row["source_root"] is not None and not self.home_scope)):
            raise invalid
        try:
            # Receipts written before cleanup folders were recorded always came from Downloads.
            found_in = self.source_root(source, row["source_root"]) if row["source_root"] else self.downloads
            if found_in == self.downloads and source.parent != self.downloads:
                raise invalid
            kept_in = None if keeper is None else self.keeper_root(keeper, row["keeper_root"])
        except ValueError:
            raise invalid from None
        device = self.root.stat().st_dev
        if not all(usable_root(directory, device) for directory in (found_in, self.recovery)):
            raise ValueError("A fixture directory changed or is protected.")
        return source, keeper, target, kept_in, found_in

    def process_item(self, db, row, action, after_mutation):
        source, keeper, target, kept_in, found_in = self.receipt_paths(row)
        proof = json.loads(row["source_proof"])
        phase = row["phase"]
        if phase == "trashing" and action == "reconcile":
            # The journal says 'trashing' before the rename, so a kill can leave the file untouched
            # in staging. If the staged copy is still exactly the proven file it was never moved:
            # it is staged again and Undo restores it from there. Nothing is guessed or removed.
            try:
                if matches(checked_file(target, self.recovery), proof):
                    self.update(db, row, "staged")
                    return
            except (OSError, ValueError):
                pass
            # Only the simulated adapter has this deterministic destination.
            if self.native_helper is not None or self.trash is None or row["trash_directory"] is None:
                return
            try:
                candidate = self.trash_location(self.trash / f"{row['run']}-{row['position']}", json.loads(row["trash_directory"]))
                if state(target, candidate, proof) != "moved":
                    return
                if not matches(checked_file(candidate, self.trash), proof):
                    return
                with db:
                    db.execute("""UPDATE items SET phase='trashed', detail='', trash_path=?
                        WHERE run=? AND position=?""", (str(candidate), row["run"], row["position"]))
            except (OSError, ValueError, TypeError) as error:
                self.update(db, row, phase, str(error))
            return
        if phase in {"trashed", "restoring-trash"}:
            if action in {"restore", "reconcile"}:
                self.restore_trash(db, row, source, proof, action, after_mutation)
            return
        if phase in {"moving", "restoring", "needs-review"}:
            if action != "reconcile":
                return
            try:
                actual = state(source, target, proof)
            except (OSError, ValueError) as error:
                self.update(db, row, phase, str(error))
                return
            resolved = {"moved": "staged", "original": "at-original"}.get(actual, phase)
            self.update(db, row, resolved, "" if resolved != phase else actual)
            return

        if action == "apply" and phase == "prepared":
            try:
                if (not matches(checked_file(source, found_in), proof) or keeper is not None and
                        evidence(checked_file(keeper, kept_in)) != json.loads(row["keeper_proof"])):
                    raise ValueError("The source or retained copy changed.")
            except (OSError, ValueError) as error:
                self.update(db, row, "skipped", str(error))
                return
            origin, destination, intent, done = source, target, "moving", "staged"
            if self.home_scope:
                try:
                    target.parent.mkdir(mode=0o700, exist_ok=True)
                except OSError as error:
                    self.update(db, row, "skipped", str(error))
                    return
        elif action == "restore" and phase == "staged":
            if os.path.lexists(source):
                self.update(db, row, phase, "The original path is occupied.")
                return
            origin, destination, intent, done = target, source, "restoring", "at-original"
        else:
            return
        self.update(db, row, intent)
        try:
            rename(origin, destination, proof)
            after_mutation()
            expected_state = "moved" if action == "apply" else "original"
            if state(source, target, proof) != expected_state:
                raise ValueError("The result could not be verified.")
        except (OSError, ValueError) as error:
            self.update(db, row, intent, str(error))
            return
        self.update(db, row, done)
        if done == "at-original":
            self.tidy(target)

    def restore_trash(self, db, row, source, proof, action, after_mutation):
        phase = row["phase"]
        try:
            if row["trash_path"] is None or row["trash_directory"] is None:
                raise ValueError("This item has no verified Trash receipt.")
            directory = json.loads(row["trash_directory"])
            target = self.trash_location(row["trash_path"], directory)
            actual = state(source, target, proof)
            if action == "reconcile" and phase == "restoring-trash":
                resolved = {"original": "at-original", "moved": "trashed"}.get(actual, phase)
                self.update(db, row, resolved, "" if resolved != phase else actual)
            elif action == "restore" and phase == "trashed":
                if actual != "moved":
                    raise ValueError("The original path is occupied or the Trash item changed.")
                phase = "restoring-trash"
                self.update(db, row, phase)
                rename(target, source, proof, source_parent=directory, trash_source=self.native_helper is not None)
                after_mutation()
                if state(source, target, proof) != "original":
                    raise ValueError("The restored file could not be verified.")
                self.update(db, row, "at-original")
        except (OSError, ValueError, TypeError) as error:
            self.update(db, row, phase, str(error))
