"""Recoverable same-volume moves of individually reviewed loose documents."""
import contextlib
import ctypes
import fcntl
import hashlib
import json
import os
from pathlib import Path
import sqlite3
import stat
import sys
import time
import unicodedata

from storage_review import (File, DOCUMENTS, duplicate_signature, organize_folder,
                            protected, skip_directory, usable_root)


def evidence(file, hashed=True):
    """Identity plus content. An unhashed proof pins the same unchanged file without reading it,
    which is enough when no retained copy has to match (large recordings stay fast)."""
    if not hashed:
        return [file.dev, file.inode, file.size, file.mtime_ns, None, None]
    digest, fork = duplicate_signature(file)
    return [file.dev, file.inode, file.size, file.mtime_ns, digest.hex(),
            None if fork is None else hashlib.sha256(fork).hexdigest()]


def matches(file, expected):
    return evidence(file, hashed=expected[4] is not None) == expected


def snapshot(path):
    file = File.read(path)
    if not file or file.links != 1 or protected(file):
        raise ValueError("The document is protected or no longer a regular single-link file.")
    return file


@contextlib.contextmanager
def parent(path, device, identity=None, *, trash=False):
    # O_NOFOLLOW_ANY validates every component on macOS. macOS privacy protection refuses
    # reading ~/.Trash without Full Disk Access, but allows a search-only descriptor (O_SEARCH),
    # which is all an exclusive rename out of the pinned directory needs.
    access = 0x40000000 if trash else os.O_RDONLY
    fd = os.open(path, access | os.O_DIRECTORY | 0x20000000)
    try:
        current = path.lstat()
        opened = os.fstat(fd)
        approved_trash = trash and path.name == ".Trash" and identity is not None
        if (opened.st_dev != device or (opened.st_dev, opened.st_ino) !=
                (current.st_dev, current.st_ino) or (not approved_trash and skip_directory(path))
                or (identity is not None and [opened.st_dev, opened.st_ino] != identity)):
            raise ValueError("A parent folder changed or is protected.")
        yield fd
    finally:
        os.close(fd)


def rename(source, target, expected, before_rename=lambda: None, *, source_parent=None, destination_parent=None, trash_source=False):
    if sys.platform != "darwin":
        raise ValueError("Document moves require macOS.")
    if not matches(snapshot(source), expected):
        raise ValueError("The document changed. Scan again before moving it.")
    with parent(source.parent, expected[0], source_parent, trash=trash_source) as src, parent(target.parent, expected[0], destination_parent) as dst:
        current = os.stat(source.name, dir_fd=src, follow_symlinks=False)
        if ([current.st_dev, current.st_ino, current.st_size, current.st_mtime_ns] != expected[:4]
                or not stat.S_ISREG(current.st_mode) or current.st_nlink != 1):
            raise ValueError("The document changed during the move.")
        before_rename()
        native = ctypes.CDLL(None, use_errno=True).renameatx_np
        native.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
        if native(src, os.fsencode(source.name), dst, os.fsencode(target.name), 0x4):
            error = ctypes.get_errno()
            raise OSError(error, os.strerror(error), str(target))
        if not trash_source:  # A search-only descriptor cannot be synced.
            os.fsync(src)
        os.fsync(dst)


def state(source, target, expected):
    def occupant(path):
        try:
            file = File.read(path)
        except FileNotFoundError:
            return "absent"
        if file and file.links == 1 and matches(file, expected):
            return "original"
        return "occupied"

    origin, destination = occupant(source), occupant(target)
    if origin == "original":
        return "original" if destination == "absent" else "move-conflict"
    if destination == "original":
        return "moved" if origin == "absent" else "restore-conflict"
    return "needs-review"


def document_rename(source, destination):
    def key(name):
        return unicodedata.normalize("NFC", name).casefold()

    return (destination.parent == source.parent
            and destination.suffix.casefold() == source.suffix.casefold()
            and key(source.name) != key(destination.name)
            and destination.name == destination.name.strip()
            and not destination.name.startswith(".")
            and len(os.fsencode(destination.name)) <= 255
            and all(character.isprintable() and character != ":" for character in destination.name))



def receipt_paths(home, row):
    number, origin, destination, recorded, phase = row
    origin, destination = Path(origin), Path(destination)
    filing = destination.parent.parent == home / "Documents" and origin.name == destination.name
    if (origin.parent != home / "Downloads" or origin.name == ".."
            or not (filing or document_rename(origin, destination))):
        raise ValueError("The recovery journal contains an invalid document path.")
    return number, origin, destination, json.loads(recorded), phase



def operate(home, journal, command, source=None, target=None, confirmed=None, before_rename=lambda: None, *, move_id=None):
    device = home.stat().st_dev
    changing = command in {"move", "rename", "move-create"}
    create = command == "move-create"
    if changing:
        if source.parent != home / "Downloads" or source.suffix.lower() not in DOCUMENTS:
            raise ValueError("Choose a loose document directly inside Downloads.")
        file = snapshot(source)
        if command == "rename":
            valid = document_rename(source, target)
            roots = (source.parent,)
        else:
            folder = organize_folder(file, home / "Documents")
            valid = folder is not None and target == folder / source.name
            roots = (source.parent, home / "Documents") if valid else ()
            if valid and not create:
                roots += (folder,)
            if create and valid:
                valid = not os.path.lexists(folder)
        if not valid or file.fresh(time.time()) or not all(usable_root(p, device) for p in roots):
            raise ValueError("Choose an older document and a safe destination or a different filename.")
        if create:
            documents = (home / "Documents").lstat()
            documents_identity = [documents.st_dev, documents.st_ino]
        expected = evidence(file)
        if confirmed != list(file.identity):
            raise ValueError("The document changed since the scan. Scan again before moving it.")
    if not journal.exists() and command in {"status", "history"}:
        return {"message": "", "can_undo": False, "history": []} if command == "history" else {
            "message": "", "can_undo": False}
    journal.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    if journal.parent.resolve() != journal.parent or journal.is_symlink():
        raise ValueError("The recovery journal path is redirected.")
    with os.fdopen(os.open(journal.with_suffix(".lock"), os.O_CREAT | os.O_NOFOLLOW | os.O_RDWR, 0o600)) as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        with contextlib.closing(sqlite3.connect(journal)) as db:
            db.execute("PRAGMA synchronous=FULL")
            db.execute("PRAGMA fullfsync=ON")
            db.execute("CREATE TABLE IF NOT EXISTS moves (id INTEGER PRIMARY KEY, source TEXT, target TEXT, evidence TEXT, phase TEXT)")
            columns = "id, source, target, evidence, phase"
            if command == "history":
                history = []
                for row in db.execute(f"SELECT {columns} FROM moves WHERE phase != 'closed' ORDER BY id DESC"):
                    number, origin, destination, recorded, _ = receipt_paths(home, row)
                    try:
                        available = state(origin, destination, recorded) == "moved"
                    except (OSError, ValueError):
                        available = False
                    history.append({"id": number, "source": str(origin), "destination": str(destination),
                                    "can_undo": available})
                return {"message": "", "can_undo": False, "history": history}
            if move_id is None:
                last = db.execute(f"SELECT {columns} FROM moves ORDER BY id DESC LIMIT 1").fetchone()
            else:
                if command != "undo" or type(move_id) is not int or move_id <= 0:
                    raise ValueError("Choose a recorded document move.")
                last = db.execute(f"SELECT {columns} FROM moves WHERE id=?", (move_id,)).fetchone()
                if not last or last[4] == "closed":
                    raise ValueError("That document move is no longer available.")
            if last and last[4] != "closed":
                number, origin, destination, recorded, phase = receipt_paths(home, last)
                actual = state(origin, destination, recorded)
                if (actual == "original" and phase in {"moving", "undoing"}) or (actual == "move-conflict" and phase == "moving"):
                    with db:
                        db.execute("UPDATE moves SET phase='closed' WHERE id=?", (number,))
                    last = None
                elif command == "undo" and actual == "moved":
                    with db:
                        db.execute("UPDATE moves SET phase='undoing' WHERE id=?", (number,))
                    rename(destination, origin, recorded, before_rename)
                    if state(origin, destination, recorded) != "original":
                        raise ValueError("Undo needs review. Check both recorded paths.")
                    with db:
                        db.execute("UPDATE moves SET phase='closed' WHERE id=?", (number,))
                    return {"message": f"Restored to {origin}", "can_undo": False}
                elif changing and actual != "moved":
                    raise ValueError(f"Resolve the previous move first. Check {origin} and {destination}.")
                elif not changing:
                    message = (f"Last move: {origin} → {destination}" if actual == "moved" else
                               f"Recovery needs review. Check {origin} and {destination}.")
                    return {"message": message, "can_undo": actual == "moved"}
            if not changing:
                return {"message": "", "can_undo": False}
            if os.path.lexists(target):
                raise ValueError("The destination already exists.")
            with db:
                number = db.execute("INSERT INTO moves(source,target,evidence,phase) VALUES (?,?,?,'moving')",
                                    (str(source), str(target), json.dumps(expected))).lastrowid
            if create:
                with parent(target.parent.parent, device, documents_identity) as fd:
                    os.mkdir(target.parent.name, mode=0o700, dir_fd=fd)
                    created = os.stat(target.parent.name, dir_fd=fd, follow_symlinks=False)
                    os.fsync(fd)
                    rename(source, target, expected, before_rename,
                           destination_parent=[created.st_dev, created.st_ino])
            else:
                rename(source, target, expected, before_rename)
            if state(source, target, expected) != "moved":
                raise ValueError("The move needs review. Check both recorded paths.")
            with db:
                db.execute("UPDATE moves SET phase='moved' WHERE id=?", (number,))
            return {"message": f"Moved to {target}", "can_undo": True}
