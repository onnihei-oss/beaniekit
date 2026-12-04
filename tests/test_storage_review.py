import dataclasses
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "guardian"))
import storage_review as review


class StorageReviewTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name).resolve()
        for name in review.SCOPES:
            (self.home / name).mkdir()
        self.now = time.time() + 35 * 86400

    def file(self, relative, content="sample"):
        p = self.home / relative
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content)
        return p

    def scan(self, scopes=review.SCOPES, age="all", **kwargs):
        return review.storage_report(self.home, scopes, age, now=self.now, **kwargs)

    def items(self, result):
        return [item for group in result["groups"] for item in group["items"]]

    def test_duplicate_and_scope(self):
        original = self.file("Documents/source.pdf")
        duplicate = self.file("Downloads/copy.pdf")
        self.file("Other/private.pdf")
        rows = self.items(self.scan())
        self.assertEqual(rows[0]["path"], str(duplicate))
        self.assertEqual(rows[0]["retained_copy"], str(original))
        self.assertFalse(self.items(self.scan(scopes=["Downloads"])))
        self.assertEqual(duplicate.read_text(), original.read_text())

    def test_selected_export_folder_reports_all_results_and_protected_assets(self):
        folder = self.home / "Code/Game/Playtest Movies"
        for index in range(1003):
            self.file(f"Code/Game/Playtest Movies/capture-{index:04}.mov")
        self.file("Code/Game/Playtest Movies/assets/original.png")
        result = self.scan(scopes=["Code"], export_folder=folder)
        self.assertEqual(len(self.items(result)), 1003)
        self.assertTrue(any(item["path"].endswith("capture-1002.mov") for item in self.items(result)))
        self.assertEqual(result["projects"]["Game"]["Protected"], 1)
        self.assertIsNotNone(result["cutoff"])

    def test_multiple_comparison_roots(self):
        self.file("Downloads/copy-a.dat", "first payload")
        self.file("Downloads/copy-b.dat", "other payload")
        self.file("Compare A/kept.dat", "first payload")
        self.file("Compare B/Nested/kept.dat", "other payload")
        roots = [self.home / "Compare A", self.home / "Compare B"]
        result = self.scan(scopes=["Downloads"], extra=roots)
        self.assertEqual(len(self.items(result)), 2)
        self.assertEqual(result["roots"], [str(self.home / "Downloads"), *map(str, roots)])
        with self.assertRaises(ValueError):
            self.scan(scopes=["Downloads"], extra=[roots[1], roots[1] / "Nested"])

    def test_same_size_different_content_and_resource_fork(self):
        self.file("Documents/source.pdf", "aaaa")
        self.file("Downloads/copy.pdf", "bbbb")
        self.assertFalse(self.items(self.scan()))
        self.file("Downloads/copy.pdf", "aaaa")
        real_xattr = review.xattr
        def forks(path, key):
            return str(path).encode() if key == "com.apple.ResourceFork" else real_xattr(path, key)
        with patch.object(review, "xattr", forks):
            self.assertFalse(self.items(self.scan()))

    def test_protected_roots_and_links(self):
        self.file("Documents/source.pdf")
        download = self.file("Downloads/copy.pdf")
        (self.home / "Downloads" / review.KEEP_MARKER).touch()
        self.assertFalse(self.items(self.scan()))
        (self.home / "Downloads" / review.KEEP_MARKER).unlink()
        download.unlink()
        download.symlink_to(self.home / "Documents/source.pdf")
        self.assertFalse(self.items(self.scan()))
        download.unlink()
        os.link(self.home / "Documents/source.pdf", download)
        self.assertFalse(self.items(self.scan()))

    def test_review_patterns_git_and_age(self):
        eligible = self.file("Code/Game/artifacts/review/movie.mp4")
        self.file("Code/Game/assets/review.mp4")
        self.file("Code/Game/screenshots/unique.png")
        self.assertEqual([i["path"] for i in self.items(self.scan())], [str(eligible)])
        self.assertFalse(self.items(self.scan(age="skip")))
        repo = self.home / "Code/Game"
        subprocess.run(["git", "init", "-q", str(repo)], check=True)
        subprocess.run(["git", "-C", str(repo), "add", "."], check=True)
        self.assertFalse(self.items(self.scan()))

    def test_recent_and_changed_files(self):
        path = self.file("Downloads/copy.pdf")
        self.file("Documents/source.pdf")
        self.assertFalse(self.items(review.storage_report(self.home, review.SCOPES, "all")))
        snapshot = review.File.read(path)
        path.write_text("changed")
        with self.assertRaises(OSError):
            review.content_hash(snapshot)

    def test_comparison_refuses_home_overlap_and_symlink(self):
        for extra in (self.home, self.home / "Documents"):
            with self.assertRaises(ValueError):
                self.scan(extra=extra)
        (self.home / "Alias").symlink_to(self.home / "Documents")
        with self.assertRaises(ValueError):
            self.scan(extra=self.home / "Alias")

    def test_installer_requires_inspection_and_organizing_collision(self):
        self.file("Downloads/Ollama-0.18.1.dmg", "installer bytes")
        self.file("Downloads/the owner CV.pdf", "cv bytes")
        rows = self.items(self.scan())
        self.assertEqual({r["kind"] for r in rows}, {"installer", "organize"})
        installer = next(row for row in rows if row["kind"] == "installer")
        self.assertIn("verified archive", installer["recovery_requirement"])
        self.assertIn("Ollama, version 0.18.1 from filename", installer["reason"])
        self.file("Documents/CV ja työhakemukset/the owner CV.pdf", "different")
        self.assertEqual([r["kind"] for r in self.items(self.scan())], ["installer"])

    def test_model_constraints_and_private_content(self):
        self.file("Downloads/Apurahapäätös.pdf", "secret document contents")
        (self.home / "Documents/Apurahat").mkdir()
        def post(endpoint, data):
            if endpoint == "show":
                return {"model_info": {"architecture": "qwen"}}
            self.assertNotIn("secret document contents", str(data))
            return {"done": True, "message": {"content": '{"d0":"f0"}'}}
        result = review.filing_advice(self.home, [], self.now, post)
        self.assertEqual(len(result["suggestions"]), 1)
        def bad(endpoint, data):
            if endpoint == "show":
                return post(endpoint, data)
            return {"done": True, "message": {"content": '{"d0":"../../outside"}'}}
        self.assertEqual(review.filing_advice(self.home, [], self.now, bad)["status"], "unavailable")
        def remote(endpoint, data):
            self.assertEqual(endpoint, "show")
            return {"remote_host": "https://example.com", "model_info": {"architecture": "qwen"}}
        self.assertEqual(review.filing_advice(self.home, [], self.now, remote)["status"], "unavailable")

    def test_financial_and_application_folders_require_evidence(self):
        file = review.File.read(self.file("Downloads/Car comparison.pdf"))
        self.assertFalse(review.filing_destination_allowed(file, Path("Laskut")))
        self.assertFalse(review.filing_destination_allowed(file, Path("REAPER Media")))
        invoice = review.File.read(self.file("Downloads/invoice 2026.pdf"))
        self.assertTrue(review.filing_destination_allowed(invoice, Path("Laskut")))

    def test_nested_assets_are_inspection_only(self):
        self.file("Downloads/Asset/texture.png")
        self.file("Documents/texture.png")
        rows = self.items(self.scan())
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["kind"], "nested-duplicate")
        self.assertIn("depend", rows[0]["reason"])

    def test_folder_names_reject_escape(self):
        folder = self.file("Downloads/Papers/receipt.pdf").parent
        def post(endpoint, data):
            if endpoint == "show":
                return {"model_info": {"architecture": "qwen"}}
            return {"done": True, "message": {"content": '{"name":"../escape","parent":"current"}'}}
        with self.assertRaises(ValueError):
            review.folder_advice(self.home, folder, review.MODEL, post)

    def group(self, result, kind):
        return next(g for g in result["groups"] if g["kind"] == kind)

    def paths(self, result, kind):
        return {item["path"] for item in self.group(result, kind)["items"]}

    def test_old_loose_archive_in_downloads_is_listed(self):
        archive = self.file("Downloads/backup.zip", "archive bytes")
        result = self.scan(scopes=["Downloads"])
        self.assertEqual(self.paths(result, "archive"), {str(archive)})
        self.assertEqual(self.group(result, "archive")["count"], 1)
        self.assertTrue(archive.exists())

    def test_all_archive_suffixes_are_listed(self):
        expected = set()
        for index, suffix in enumerate(sorted(review.ARCHIVES)):
            expected.add(str(self.file(f"Downloads/item{index}{suffix}", f"bytes {index}")))
        self.assertEqual(self.paths(self.scan(scopes=["Downloads"]), "archive"), expected)

    def test_fresh_archive_is_not_listed(self):
        self.file("Downloads/new.zip")
        result = review.storage_report(self.home, ["Downloads"], "all", now=time.time())
        self.assertEqual(self.group(result, "archive")["count"], 0)

    def test_archive_in_downloads_subfolder_is_not_listed(self):
        self.file("Downloads/Folder/nested.zip")
        result = self.scan(scopes=["Downloads"])
        self.assertEqual(self.group(result, "archive")["items"], [])

    def test_installer_stays_in_installer_group_not_archive(self):
        installer = self.file("Downloads/Tool-1.0.dmg", "installer bytes")
        archive = self.file("Downloads/data.tar", "tar bytes")
        result = self.scan(scopes=["Downloads"])
        self.assertEqual(self.paths(result, "installer"), {str(installer)})
        self.assertEqual(self.paths(result, "archive"), {str(archive)})

    def recording_report(self, folders, **kwargs):
        return self.scan(scopes=["Downloads"], recordings=folders, **kwargs)

    def test_old_video_in_recordings_folder_is_listed_including_nested(self):
        folder = self.home / "Recordings"
        top = self.file("Recordings/a.mov", "video a")
        nested = self.file("Recordings/Session/Deep/b.mp4", "video b")
        result = self.recording_report([folder])
        self.assertEqual(self.paths(result, "recording"), {str(top), str(nested)})
        self.assertIn(str(folder), result["roots"])
        self.assertTrue(top.exists() and nested.exists())

    def test_all_video_suffixes_are_listed_in_recordings(self):
        expected = set()
        for index, suffix in enumerate(sorted(review.VIDEO)):
            expected.add(str(self.file(f"Recordings/clip{index}{suffix}", f"video {index}")))
        result = self.recording_report([self.home / "Recordings"])
        self.assertEqual(self.paths(result, "recording"), expected)

    def test_fresh_video_in_recordings_folder_is_not_listed(self):
        self.file("Recordings/new.mov")
        result = review.storage_report(
            self.home, ["Downloads"], "all", now=time.time(), recordings=[self.home / "Recordings"])
        self.assertEqual(self.group(result, "recording")["count"], 0)

    def test_non_video_files_in_recordings_folder_are_not_listed(self):
        self.file("Recordings/notes.txt")
        self.file("Recordings/frame.png")
        result = self.recording_report([self.home / "Recordings"])
        self.assertEqual(self.group(result, "recording")["items"], [])

    def test_hard_linked_video_in_recordings_folder_is_not_listed(self):
        original = self.file("Recordings/original.mov", "shared video")
        os.link(original, self.home / "Recordings/second-name.mov")
        result = self.recording_report([self.home / "Recordings"])
        self.assertEqual(self.group(result, "recording")["items"], [])

    def test_video_outside_recordings_folder_is_not_listed(self):
        self.file("Recordings/in.mov", "in")
        self.file("Elsewhere/out.mov", "out")
        result = self.recording_report([self.home / "Recordings"])
        self.assertEqual({Path(p).name for p in self.paths(result, "recording")}, {"in.mov"})

    def test_recordings_folder_must_be_inside_home_and_unprotected(self):
        (self.home / "Recordings").mkdir()
        (self.home / "Library/Caches").mkdir(parents=True)
        with tempfile.TemporaryDirectory() as outside:
            for folder in (Path(outside).resolve(), self.home, self.home / "Library/Caches"):
                with self.subTest(folder=str(folder)):
                    with self.assertRaises(ValueError):
                        self.recording_report([folder])

    def test_every_project_follows_the_same_rules_and_review_output_is_never_a_kept_copy(self):
        # Owner decision of 2026-11-23: no project is excluded by name; every project gets the same
        # protection. The picked export folder is listed in full, the project's source assets are not.
        picked = self.home / "Code/graybox/takes"
        take = self.file("Code/graybox/takes/run 1/take.avi", "take")
        frame = self.file("Code/graybox/takes/frame.png")
        self.file("Code/graybox/source_assets/texture.png", "texture")
        # The same bytes in Downloads: review output in the export folder is not a kept copy, so the
        # Downloads file is not offered as a duplicate.
        self.file("Downloads/frame copy.png")
        rows = self.items(self.scan(export_folder=str(picked)))
        self.assertEqual(sorted(row["path"] for row in rows), sorted([str(take), str(frame)]))
        self.assertEqual({row["kind"] for row in rows}, {"review-media"})
        # Outside the export folder the same file is an ordinary kept copy.
        rows = self.items(self.scan(scopes=["Downloads", "Code"]))
        self.assertIn("duplicate", {row["kind"] for row in rows})

if __name__ == "__main__":
    unittest.main()
