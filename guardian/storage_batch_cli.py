"""Process protocol for the disposable Storage Guardian UI fixture."""
from contextlib import closing
import fcntl
import json
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import sys
import tempfile
import time

from storage_batch import Batch, checked_file
from storage_move import rename
from storage_review import AGES, GitStatus, files_in, find_duplicates, stable_copy, storage_report, usable_root


def token(row):
    return f"{row['run']}-{row['position']}"


REMOVABLE = ("duplicate", "review-media", "recording", "installer", "archive")


def open_home(options, helper):
    """The owner's own folders. Duplicates need a kept copy in a selected or comparison folder;
    review exports, recordings, installers and archives are removed without one (owner decision
    of 2026-11-22 in docs/DECISIONS_AND_OPEN_QUESTIONS.md)."""
    home = Path.home().resolve(strict=True)
    if not isinstance(options, dict) or set(options) - {"scopes", "compare", "age", "export_folder", "recordings"}:
        raise ValueError("Invalid folder selection.")
    scopes, compare = options.get("scopes", []), options.get("compare", [])
    recordings, export = options.get("recordings", []), options.get("export_folder")
    age = options.get("age", "skip")
    folders = lambda value: (isinstance(value, list) and len(value) <= 16 and len(set(map(str, value))) == len(value)
                             and all(isinstance(path, str) and Path(path).is_absolute() for path in value))
    if (not isinstance(scopes, list) or set(scopes) - {"Documents", "Code"} or len(set(scopes)) != len(scopes)
            or not folders(compare) or not folders(recordings) or age not in AGES
            or not (export is None or isinstance(export, str) and Path(export).is_absolute())):
        raise ValueError("Invalid folder selection.")
    batch = Batch(home=home, native_helper=helper,
                  keeper_roots=[home / name for name in scopes] + [Path(path) for path in compare],
                  source_roots=[home / "Code"] * ("Code" in scopes) + [Path(path) for path in recordings])
    batch.options = dict(scopes=scopes, compare=compare, age=age, export=export, recordings=recordings)
    return batch


def scan_home(batch, db):
    options = batch.options
    code = "Code" in options["scopes"]
    report = storage_report(batch.root, ["Downloads", *options["scopes"]], options["age"] if code else "skip",
                            options["compare"], export_folder=options["export"] if code else None,
                            recordings=options["recordings"])
    entries = []
    for group in report["groups"]:
        for item in group["items"] if group["kind"] in REMOVABLE else []:
            if group["kind"] != "duplicate":
                entries.append((Path(item["path"]), None, group["kind"]))
            elif any(Path(item["retained_copy"]).is_relative_to(root) for root in batch.keeper_roots):
                entries.append((Path(item["path"]), Path(item["retained_copy"])))
    # Groups arrive largest file first; keep that order within each kind so the first page and
    # "Select all" (500 files per cleanup) cover the most space.
    entries.sort(key=lambda entry: REMOVABLE.index(entry[2] if len(entry) > 2 else "duplicate"))
    run = batch.prepare(entries, inventory=True) if entries else None
    with db:
        db.execute("""DELETE FROM items WHERE phase='prepared' AND run IS NOT ?
            AND run NOT IN (SELECT run FROM approved)""", (run,))
    left_out = batch.left_out if entries else 0
    counts = {row["kind"]: {"count": row[1], "bytes": row[2]} for row in db.execute(
        """SELECT kind, count(*), coalesce(sum(json_extract(source_proof, '$[2]')), 0)
           FROM items WHERE run=? AND phase='prepared' GROUP BY kind""", (run,))}
    return dict(page(db, run, 0, ""), unreadable=report["error_count"] + left_out, warnings=report["warnings"],
                kinds=counts, cutoff=report["cutoff"])


def open_fixture(value, *, native_helper=None):
    root = Path(value)
    parents = {Path(tempfile.gettempdir()).resolve(), Path("/private/tmp")}
    if root.parent not in parents or root.resolve(strict=True) != root:
        raise ValueError("Select a disposable fixture in the temporary directory.")
    if not root.name.startswith("guardian-fixture-") or root.stat().st_uid != os.getuid():
        raise ValueError("Select an owned Guardian fixture.")
    trash = root / "SimulatedTrash"
    batch = Batch(root, trash=trash, native_helper=native_helper)
    if not all(usable_root(path, root.stat().st_dev) for path in (batch.downloads, batch.keepers)):
        raise ValueError("The fixture requires safe Downloads and Keepers directories.")
    if native_helper is None:
        trash.mkdir(mode=0o700, exist_ok=True)
        batch.trash_identity()
    return batch


def scan(batch, db):
    device = batch.root.stat().st_dev
    errors = []
    downloads = list(files_in(batch.downloads, device, errors, flat=True))
    keepers = [file for file in files_in(batch.keepers, device, errors)
               if stable_copy(file, batch.keepers)]
    actions = [item for item in find_duplicates(downloads, keepers, time.time(), errors)
               if item.keeper.path.is_relative_to(batch.keepers)]
    if errors:
        raise ValueError("Some fixture files were unreadable. Check the fixture and scan again.")
    pairs = sorted((item.file.path, item.keeper.path) for item in actions)
    run = batch.prepare(pairs, inventory=True) if pairs else None
    forget_unapproved(db, run)
    return page(db, run, 0, "")


PAGE_SIZE = 100


def matching(db, run, query, kind):
    db.create_function("fold", 1, str.casefold)
    condition = "run=? AND phase='prepared' AND instr(fold(source),?) > 0"
    params = (run, query.casefold())
    if kind:
        condition, params = condition + " AND kind=?", (*params, kind)
    count, total = db.execute(f"""SELECT count(*), coalesce(sum(json_extract(source_proof, '$[2]')), 0)
                               FROM items WHERE {condition}""", params).fetchone()
    return condition, params, count, total


def page(db, run, offset, query, kind=""):
    condition, params, count, total = matching(db, run, query, kind)
    rows = db.execute(f"""SELECT run, position, source, keeper, source_proof, kind,
                       EXISTS (SELECT 1 FROM selected WHERE selected.run=items.run
                               AND selected.position=items.position) AS chosen
                       FROM items WHERE {condition}
                       ORDER BY position LIMIT ? OFFSET ?""", (*params, PAGE_SIZE, offset))
    return dict({"run": run, "offset": offset, "total": count, "total_bytes": total, "items": [
        {"id": token(row), "source": row["source"], "keeper": row["keeper"], "kind": row["kind"],
         "bytes": json.loads(row["source_proof"])[2], "selected": bool(row["chosen"])}
        for row in rows
    ]}, **selection(db, run))


def forget_unapproved(db, run):
    """A new scan replaces every earlier unapproved scan and its selection."""
    with db:
        db.execute("""DELETE FROM items WHERE phase='prepared' AND run IS NOT ?
            AND run NOT IN (SELECT run FROM approved)""", (run,))
        db.execute("""DELETE FROM selected WHERE run IS NOT ?
            AND run NOT IN (SELECT run FROM approved)""", (run,))


def selection(db, run):
    """Totals of the selection; `selected_unique` counts files with no other copy (not duplicates)."""
    count, total, unique = db.execute("""SELECT count(*), coalesce(sum(json_extract(items.source_proof, '$[2]')), 0),
        coalesce(sum(CASE WHEN coalesce(items.kind, CASE WHEN items.keeper IS NULL THEN 'unique'
                                                    ELSE 'duplicate' END) != 'duplicate' THEN 1 ELSE 0 END), 0)
        FROM selected JOIN items USING(run, position) WHERE selected.run=? AND items.phase='prepared'""",
                              (run,)).fetchone()
    return {"selected_count": count, "selected_bytes": total, "selected_unique": unique}


def select(db, run, mode, query, kind=""):
    """Selects or deselects every item matching the search and kind. There is no count limit:
    the selection lives in the journal, not on the command line."""
    condition, params, _, _ = matching(db, run, query, kind)
    with db:
        if mode == "add":
            db.execute(f"INSERT OR IGNORE INTO selected (run, position) SELECT run, position FROM items WHERE {condition}",
                       params)
        else:
            db.execute(f"""DELETE FROM selected WHERE run=? AND position IN
                (SELECT position FROM items WHERE {condition})""", (run, *params))
    return dict(run=run, **selection(db, run))


def pick(db, run, mode, ids):
    """Selects or deselects the listed items of one page."""
    positions = {}
    for item in ids:
        prefix, _, position = item.rpartition("-")
        if prefix != run or not position.isdigit() or len(position) > 9:
            raise ValueError("The selection is stale. Scan again.")
        positions[item] = int(position)
    prepared = {row[0] for row in db.execute("SELECT position FROM items WHERE run=? AND phase='prepared'", (run,))}
    if len(positions) != len(ids) or not set(positions.values()) <= prepared:
        raise ValueError("The selection is stale. Scan again.")
    with db:
        if mode == "add":
            db.executemany("INSERT OR IGNORE INTO selected (run, position) VALUES (?, ?)",
                           [(run, position) for position in positions.values()])
        else:
            db.executemany("DELETE FROM selected WHERE run=? AND position=?",
                           [(run, position) for position in positions.values()])
    return dict(run=run, **selection(db, run))


def progress(journal, run):
    """Read without the command lock, so the app can show progress while an apply runs."""
    if not re.fullmatch(r"[0-9a-f]{32}", run) or not journal.is_file() or journal.is_symlink():
        raise ValueError("Invalid fixture run.")
    with closing(sqlite3.connect(f"file:{journal}?mode=ro", uri=True, timeout=1)) as db:
        phases = dict(db.execute("""SELECT phase, count(*) FROM items WHERE run=? AND phase != 'excluded'
            GROUP BY phase""", (run,)).fetchall())
    finished = sum(phases.get(phase, 0) for phase in ("trashed", "skipped", "needs-review", "at-original"))
    return {"run": run, "total": sum(phases.values()), "done": finished, "phases": phases}


RECOVERABLE = {"moving", "staged", "trashing", "trashed", "restoring", "restoring-trash", "needs-review"}


def history(db):
    runs = []
    for row in db.execute("""SELECT approved.run, approved.created, items.phase, count(*) AS count
            FROM approved JOIN items USING(run) WHERE items.phase != 'excluded'
            GROUP BY approved.id, items.phase ORDER BY approved.id DESC"""):
        if not runs or runs[-1]["run"] != row["run"]:
            runs.append({"run": row["run"], "created": row["created"], "count": 0, "recoverable": 0})
        runs[-1]["count"] += row["count"]
        if row["phase"] in RECOVERABLE:
            runs[-1]["recoverable"] += row["count"]
    return runs


def execute(batch, verb, args):
    if (verb in {"scan", "history"} and args or verb == "page" and len(args) not in (3, 4)
            or verb == "receipt" and len(args) != 1 or verb == "select" and len(args) not in (3, 4)
            or verb in {"page", "select"} and len(args) == 4 and args[-1] not in REMOVABLE
            or verb in {"select", "pick"} and (len(args) < 2 or args[1] not in {"add", "remove"})
            or verb == "pick" and not 3 <= len(args) <= 502
            or verb == "undo" and not 1 <= len(args) <= 501
            or verb == "apply" and not 1 <= len(args) <= 501
            or verb not in {"scan", "history", "page", "select", "pick", "receipt", "apply", "undo"}):
        raise ValueError("Invalid fixture command.")
    with closing(batch.connect()) as db:
        with db:
            db.execute("CREATE TABLE IF NOT EXISTS approved (id INTEGER PRIMARY KEY, run TEXT UNIQUE, created REAL)")
            if "created" not in {column["name"] for column in db.execute("PRAGMA table_info(approved)")}:
                db.execute("ALTER TABLE approved ADD COLUMN created REAL")
            db.execute("""CREATE TABLE IF NOT EXISTS selected (run TEXT NOT NULL, position INTEGER NOT NULL,
                PRIMARY KEY (run, position))""")
        if verb == "scan":
            return scan_home(batch, db) if batch.home_scope else scan(batch, db)
        if verb == "history":
            runs = history(db)
            run = runs[0]["run"] if runs else None
        else:
            run = args[0]
            if not re.fullmatch(r"[0-9a-f]{32}", run):
                raise ValueError("Invalid fixture run.")
            approved = db.execute("SELECT 1 FROM approved WHERE run=?", (run,)).fetchone()
            if verb in {"select", "pick"}:
                if approved:
                    raise ValueError("The scan page is stale or invalid. Scan again.")
                if verb == "select":
                    return select(db, run, *args[1:])
                return pick(db, run, args[1], args[2:])
            if verb == "page":
                if approved or not args[1].isascii() or not args[1].isdigit() or len(args[1]) > 9:
                    raise ValueError("The scan page is stale or invalid. Scan again.")
                return page(db, run, int(args[1]), *args[2:])
            if verb == "apply":
                rows = batch.receipts(run)
                if len(args) == 1:
                    # The owner's selection kept in the journal, with no count limit.
                    chosen = {row[0] for row in db.execute("SELECT position FROM selected WHERE run=?", (run,))}
                    selected = {token(row) for row in rows if row["position"] in chosen}
                    if not selected:
                        raise ValueError("Select at least one file.")
                else:
                    selected = set(args[1:])
                    if len(selected) != len(args) - 1:
                        raise ValueError("The selection is stale. Scan again.")
                available = {token(row) for row in rows if row["phase"] == "prepared"}
                if approved or not selected <= available:
                    raise ValueError("The selection is stale. Scan again.")
                if batch.native_helper is not None:
                    # Check permissions and volume while the originals are still in Downloads.
                    for row in rows:
                        # The helper checks permissions and volume for loose Downloads files up front;
                        # files from other folders get the same check once they are staged.
                        if token(row) in selected and Path(row["source"]).parent == batch.downloads:
                            source = checked_file(Path(row["source"]), batch.downloads)
                            pin = batch.native_request(source, "preflight")["directory"]
                            if pin != batch.native_pin(batch.trash_identity()):
                                raise ValueError("Native Trash preflight returned a different directory.")
                with db:
                    db.execute("INSERT INTO approved (run,created) VALUES (?,?)", (run, time.time()))
                    db.executemany("UPDATE items SET phase='excluded' WHERE run=? AND position=?",
                                   [(run, row["position"]) for row in rows
                                    if token(row) not in selected])

                # A review export that became tracked or staged in Git since the scan stays where it is.
                exports = [row for row in rows if row["kind"] == "review-media" and token(row) in selected]
                if exports:
                    git = GitStatus(batch.root / "Code")
                    with db:
                        db.executemany("""UPDATE items SET phase='skipped',
                            detail='Now tracked in Git, or the Git check is unavailable.'
                            WHERE run=? AND position=?""", [(run, row["position"]) for row in exports
                                                            if not git.may_remove(Path(row["source"]))])

                def simulated_trash(source, proof):
                    destination = batch.trash / source.name
                    rename(source, destination, proof)
                    return str(destination)

                batch.process(run, "apply")
                batch.trash_fixture(run, simulated_trash)
            else:
                if not approved:
                    raise ValueError("No approved fixture run to undo.")
                if verb == "undo":
                    positions = None
                    if args[1:]:
                        available = {token(row): row["position"]
                                     for row in batch.receipts(run) if row["phase"] in RECOVERABLE}
                        if len(set(args[1:])) != len(args) - 1 or not set(args[1:]) <= available.keys():
                            raise ValueError("The restore selection has changed. Refresh history.")
                        positions = {available[token] for token in args[1:]}
                    batch.process(run, "reconcile", positions=positions)
                    batch.process(run, "restore", positions=positions)
            runs = history(db)
    items = [dict({key: row[key] for key in ("source", "keeper", "phase", "detail", "trash_path", "kind")},
                  id=token(row), bytes=json.loads(row["source_proof"])[2])
             for row in batch.receipts(run) if row["phase"] != "excluded"] if run else []
    return {"run": run, "items": items, "runs": runs}


def main():
    try:
        args = sys.argv[1:]
        helper = None
        mode = args[0] if args and args[0] in {"--native-fixture", "--home"} else None
        if mode:
            args = args[1:]
            root = Path(__file__).resolve().parents[1]
            # A packaged app sits beside this folder; a development build sits in .build.
            helper = next((path for path in (root / "BeanieKit.app/Contents/MacOS/GuardianTrash",
                                             root / ".build/BeanieKit.app/Contents/MacOS/GuardianTrash")
                           if path.is_file()), None)
            if helper is None or helper.resolve(strict=True) != helper or not os.access(helper, os.X_OK):
                raise ValueError("The packaged native Trash helper is unavailable.")
        if len(args) < 2:
            raise ValueError("Expected a fixture path and command.")
        if mode == "--home":
            batch = open_home(json.loads(args[0]), helper)
        else:
            batch = open_fixture(args[0], native_helper=helper)
        if args[1] == "progress":
            if len(args) != 3:
                raise ValueError("Invalid fixture command.")
            print(json.dumps(progress(batch.path, args[2])))
            return 0
        lock = batch.recovery / "command.lock"
        with os.fdopen(os.open(lock, os.O_CREAT | os.O_NOFOLLOW | os.O_RDWR, 0o600)) as stream:
            fcntl.flock(stream, fcntl.LOCK_EX)
            result = execute(batch, args[1], args[2:])
        print(json.dumps(result))
    except (OSError, ValueError, KeyError, TypeError, sqlite3.Error, subprocess.TimeoutExpired) as error:
        print(json.dumps({"error": str(error)}))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
