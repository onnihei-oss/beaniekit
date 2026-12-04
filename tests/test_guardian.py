import importlib.util
from contextlib import contextmanager
import json
import sys
import tempfile
import os
import subprocess
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("guardian", ROOT / "guardian" / "beaniekit_guardian.py")
assert SPEC and SPEC.loader
guardian = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = guardian
SPEC.loader.exec_module(guardian)


class GuardianTests(unittest.TestCase):
    def test_init_is_non_overwriting(self):
        with tempfile.TemporaryDirectory() as root:
            config = Path(root).resolve() / "config.json"
            self.assertEqual(guardian.config_init(config)["status"], "created")
            original = config.read_bytes()
            self.assertEqual(guardian.config_init(config)["status"], "existing")
            self.assertEqual(config.read_bytes(), original)

    def test_download_scan_dry_run_does_not_move(self):
        with tempfile.TemporaryDirectory() as root:
            downloads = Path(root).resolve() / "Downloads"
            sorted_path = Path(root).resolve() / "Sorted"
            downloads.mkdir()
            pdf = downloads / "example.zip"
            pdf.write_bytes(b"sample")
            config = {"downloads": {"path": str(downloads), "sorted_path": str(sorted_path),
                                    "minimum_age_days": 7}}
            with patch.object(guardian, "file_age_days", return_value=30):
                report = guardian.tidy_downloads(config, apply=False)
            self.assertEqual(report["count"], 1)
            self.assertTrue(pdf.exists())
            self.assertFalse(sorted_path.exists())

    def test_symlinks_never_scanned_for_cleanup(self):
        with tempfile.TemporaryDirectory() as root:
            base = Path(root).resolve()
            downloads = base / "Downloads"
            downloads.mkdir()
            target = base / "do-not-touch.mov"
            target.write_bytes(b"retain")
            (downloads / "linked.mov").symlink_to(target)
            config = {"downloads": {"path": str(downloads), "minimum_age_days": 0}}
            result, errors = guardian.scan_downloads(config)
            self.assertEqual(result, [])
            self.assertEqual(target.read_bytes(), b"retain")

    def test_captures_have_no_default_source(self):
        self.assertEqual(guardian.CONFIG_TEMPLATE["captures"]["sources"], [])
        self.assertFalse(guardian.CONFIG_TEMPLATE["captures"]["rclone_remote"])

    def test_prune_requires_explicit_confirmation(self):
        with tempfile.TemporaryDirectory() as root:
            config = Path(root).resolve() / "config.json"
            guardian.config_init(config)
            cfg = guardian.read_config(config)
            with self.assertRaises(guardian.GuardianError):
                guardian.prune_verified(cfg, config, apply=True, confirm="")
            preview = guardian.prune_verified(cfg, config, apply=False, confirm="")
            self.assertEqual(preview["count"], 0)

    def test_no_implicit_scan_root(self):
        self.assertEqual(guardian.CONFIG_TEMPLATE["downloads"]["path"], "")
        files, errors = guardian.scan_downloads({})
        self.assertEqual(files, [])
        self.assertTrue(errors)
        for value in ("", "relative", "~/Downloads/../Pictures"):
            with self.assertRaises(guardian.GuardianError):
                guardian.path_from(value)

    def test_symlink_root_and_symlink_ancestor_are_blocked(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            target = base / "outside"
            target.mkdir()
            (target / "old.zip").write_text("untouched")
            (target / "nested").mkdir()
            link = base / "selected"
            link.symlink_to(target, target_is_directory=True)
            for root in (link, link / "nested"):
                files, errors = guardian.scan_downloads({"downloads": {"path": str(root), "minimum_age_days": 0}})
                self.assertFalse(files)
                self.assertTrue(any("Symlink" in e for e in errors))

    def test_hardlinks_unknown_and_personal_originals_are_protected(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            for name in ("photo.jpg", "recording.wav", "notes.md", "scene.blend", "unknown.data"):
                (base / name).write_text("original")
            source = base / "source.zip"
            source.write_text("hardlink")
            os.link(source, base / "alias.zip")
            files, errors = guardian.scan_downloads({"downloads": {"path": str(base), "minimum_age_days": 0}})
            self.assertEqual(files, [])
            self.assertFalse(errors)

    def test_capture_scan_skips_nested_links_projects_and_libraries(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            selected = base / "captures"
            selected.mkdir()
            (selected / "good.mp4").write_text("video")
            outside = base / "outside"
            outside.mkdir()
            (outside / "private.mp4").write_text("outside")
            (selected / "linked").symlink_to(outside, target_is_directory=True)
            for name in ("repo", "Photos.photoslibrary", "Song.logicx"):
                folder = selected / name
                folder.mkdir()
                (folder / "protected.mp4").write_text("protected")
            (selected / "repo" / ".git").mkdir()
            cfg = {"captures": {"sources": [{"name": "test", "path": str(selected)}]}}
            with patch.object(guardian, "file_age_days", return_value=30):
                files, errors = guardian.scan_captures(cfg, {"items": {}})
            self.assertEqual([f["name"] for f in files], ["good.mp4"])
            self.assertTrue(any("project" in e for e in errors))
            self.assertEqual((outside / "private.mp4").read_text(), "outside")

    def test_project_ancestor_and_configured_project_are_blocked(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            (base / ".git").mkdir()
            nested = base / "captures"
            nested.mkdir()
            with self.assertRaises(guardian.GuardianError):
                guardian.validate_scan_root(str(nested), {})
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            with self.assertRaises(guardian.GuardianError):
                guardian.validate_scan_root(str(base), {"projects": [{"path": str(base)}]})

    def test_old_upload_receipt_never_grants_removal_eligibility(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            file = base / "old.mp4"
            file.write_bytes(b"fixture")
            st = file.stat()
            manifest = {"items": {str(file): {"status": "verified", "size": st.st_size, "mtime_ns": st.st_mtime_ns}}}
            cfg = {"captures": {"sources": [{"path": str(base)}]}}
            with patch.object(guardian, "file_age_days", return_value=30):
                files, errors = guardian.scan_captures(cfg, manifest)
            self.assertFalse(files[0]["archived"])
            self.assertEqual(files[0]["action"], "archive-preview")
            self.assertTrue(files[0]["legacy_remote_receipt"])
            preview = guardian.prune_verified(cfg, base / "config.json", False, "")
            self.assertFalse(preview["enabled"])
            self.assertEqual(preview["count"], 0)

    def test_every_mutation_is_blocked_even_with_old_confirmation(self):
        with tempfile.TemporaryDirectory() as temporary:
            config = Path(temporary).resolve() / "config.json"
            with patch.object(guardian.subprocess, "run") as command, patch.object(Path, "unlink") as unlink:
                actions = [lambda: guardian.prune_verified({}, config, True, "DELETE_VERIFIED_CAPTURES"),
                           lambda: guardian.tidy_downloads({}, True),
                           lambda: guardian.archive_captures({}, config, True),
                           lambda: guardian.backup_projects({}, True)]
                for action in actions:
                    with self.assertRaisesRegex(guardian.GuardianError, "disabled in Sprint 0"):
                        action()
                command.assert_not_called()
                unlink.assert_not_called()

    def test_scan_folder_cli_needs_no_home_configuration_or_writes(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            selected = base / "selected"
            selected.mkdir()
            (selected / "original.zip").write_bytes(b"original")
            before = sorted(str(p.relative_to(base)) for p in base.rglob("*"))
            env = dict(os.environ, HOME=str(base), PYTHONDONTWRITEBYTECODE="1")
            run = subprocess.run([sys.executable, "-B", str(ROOT / "guardian/beaniekit_guardian.py"),
                                  "scan-folder", "--path", str(selected)], capture_output=True, text=True, env=env, timeout=5)
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            data = json.loads(run.stdout)
            self.assertTrue(data["read_only"])
            self.assertEqual(data["removal_eligible_bytes"], 0)
            self.assertEqual(before, sorted(str(p.relative_to(base)) for p in base.rglob("*")))
            self.assertEqual((selected / "original.zip").read_bytes(), b"original")

    def test_init_preserves_existing_parent_permissions_and_broken_link(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            base.chmod(0o755)
            config = base / "config.json"
            guardian.config_init(config)
            self.assertEqual(base.stat().st_mode & 0o777, 0o755)
            link = base / "broken.json"
            link.symlink_to(base / "must-not-exist")
            self.assertEqual(guardian.config_init(link)["status"], "existing")
            self.assertFalse((base / "must-not-exist").exists())

    def test_ancestor_of_protected_home_cannot_be_used_as_capture_root(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            home = base / "user"
            pictures = home / "Pictures"
            pictures.mkdir(parents=True)
            (pictures / "original.mp4").write_bytes(b"protected")
            cfg = {"captures": {"sources": [{"path": str(base)}]}}
            with patch.object(guardian.Path, "home", return_value=home):
                files, errors = guardian.scan_captures(cfg, {"items": {}})
            self.assertFalse(files)
            self.assertTrue(any("Protected" in e for e in errors))

    def test_descriptor_walk_does_not_follow_replaced_root(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            root = base / "selected"
            root.mkdir()
            (root / "selected.zip").write_bytes(b"selected")
            outside = base / "outside"
            outside.mkdir()
            (outside / "private.zip").write_bytes(b"private")
            original_scandir = guardian.os.scandir
            replaced = []
            def replace_after_open(fd):
                if not replaced:
                    root.rename(base / "original")
                    root.symlink_to(outside, target_is_directory=True)
                    replaced.append(True)
                return original_scandir(fd)
            with patch.object(guardian.os, "scandir", side_effect=replace_after_open):
                files = list(guardian.iter_selected_files(root, {}, False, []))
            self.assertEqual([path.name for path, st in files], ["selected.zip"])
            self.assertEqual((outside / "private.zip").read_bytes(), b"private")

    def test_entry_limit_marks_scan_incomplete(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            for name in ("one.zip", "two.zip", "three.zip", "four.zip"):
                (base / name).write_bytes(b"fixture")
            with patch.object(guardian, "MAX_SCAN_FILES", 2):
                files, errors = guardian.scan_downloads({"downloads": {"path": str(base), "minimum_age_days": 0}})
            self.assertEqual(len(files), 2)
            self.assertTrue(any("limit" in e for e in errors))

    def test_project_marker_after_enumeration_limit_still_protects_tree(self):
        with tempfile.TemporaryDirectory() as temporary:
            base = Path(temporary).resolve()
            repo = base / "nested-repo"
            repo.mkdir()
            (repo / "clip.mp4").write_bytes(b"project asset")
            for i in range(5):
                (repo / f"filler{i}").write_text("fixture")
            (repo / ".git").mkdir()
            original = guardian.os.scandir
            @contextmanager
            def marker_last(fd):
                with original(fd) as entries:
                    ordered = sorted(list(entries), key=lambda entry: entry.name == ".git")
                yield iter(ordered)
            cfg = {"captures": {"sources": [{"path": str(base)}]}}
            with patch.object(guardian.os, "scandir", side_effect=marker_last), patch.object(guardian, "MAX_SCAN_FILES", 3), patch.object(guardian, "file_age_days", return_value=30):
                files, errors = guardian.scan_captures(cfg, {"items": {}})
            self.assertEqual(files, [])
            self.assertTrue(any("protected project" in error for error in errors))


if __name__ == "__main__":
    unittest.main()
