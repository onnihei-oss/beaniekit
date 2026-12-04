"""Tests for scripts/public_tree.py on a throwaway git repository; nothing outside a temp folder is touched."""
import json
import os
import struct
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import zlib

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import public_tree
import image_metadata


def png_chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)


def tiny_png(*extra):
    """A valid 1x1 grey PNG with the given extra chunks before the image data."""
    header = png_chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 0, 0, 0, 0))
    body = png_chunk(b"IDAT", zlib.compress(b"\x00\x80"))
    return image_metadata.PNG_SIGNATURE + header + b"".join(extra) + body + png_chunk(b"IEND", b"")


class PublicTreeTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.temp = Path(folder.name).resolve()
        self.repo = self.temp / "repo"
        files = {
            "README.md": "BeanieKit by someone. Open /Users/alice/Code/BeanieKit and The Hush.\n",
            "docs/plan.md": "the-hush-graybox is a private project folder. Built on hostbox.\n",
            "qa/run.log": "raw log /Users/alice\n",
            "docs/readiness/notes.md": "private notes\n",
            "prompts/start.md": "prompt\n",
            "Sources/A.swift": "let a = 1 // clean\n",
            "art/icon.png": "",
            "PACKAGE_MANIFEST.json": json.dumps({"package": "x", "entries": []}),
        }
        for name, text in files.items():
            path = self.repo / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text)
        (self.repo / "art/icon.png").write_bytes(tiny_png(png_chunk(b"tEXt", b"Author\x00alice")))
        for command in (["init", "-q"], ["add", "-A"],
                        ["-c", "user.name=t", "-c", "user.email=t@example.invalid", "commit", "-q", "-m", "fixture"]):
            subprocess.run(["git", "-C", str(self.repo), *command], check=True, capture_output=True)
        self.config = {"replace": {"The Hush": "a private project", "the-hush": "private-project"},
                       "forbid": ["hostbox"], "exclude": []}

    def test_check_finds_every_personal_line_and_lists_images(self):
        patterns = public_tree.personal_patterns(self.config, user="alice")
        out = open(os.devnull, "w")
        self.addCleanup(out.close)
        files = [self.repo / name for name in ("README.md", "docs/plan.md", "Sources/A.swift", "art/icon.png")]
        # Two text lines, plus the icon: its tEXt chunk is metadata, and it holds the account name.
        self.assertEqual(public_tree.check(files, self.repo, patterns, show=out), 4)

    def test_main_refuses_without_a_config(self):
        missing = str(self.temp / "no-such.json")
        with self.assertRaises(SystemExit):
            public_tree.main(["build", "--out", str(self.temp / "out"), "--config", missing])
        self.assertFalse((self.temp / "out").exists())

    def test_terms_match_in_any_case(self):
        patterns = public_tree.personal_patterns(self.config, user="alice")
        notes = self.temp / "notes.md"
        notes.write_text("Backups go to HostBox.\nTHE HUSH ships later.\nA hostboxes word is not the host.\n")
        out = open(os.devnull, "w")
        self.addCleanup(out.close)
        self.assertEqual(public_tree.check([notes], self.temp, patterns, show=out), 2)
        self.assertEqual(public_tree.term_pattern("hostbox").sub("the backup server", "On HostBox."), "On the backup server.")

    def test_build_puts_a_stand_in_over_its_target_and_leaves_the_stand_in_out(self):
        (self.repo / "stand-in").mkdir()
        (self.repo / "stand-in/plan.md").write_text("A neutral plan.\n")
        for command in (["add", "-A"], ["-c", "user.name=t", "-c", "user.email=t@example.invalid", "commit", "-q", "-m", "s"]):
            subprocess.run(["git", "-C", str(self.repo), *command], check=True, capture_output=True)
        original = public_tree.ROOT
        public_tree.ROOT = self.repo
        self.addCleanup(setattr, public_tree, "ROOT", original)
        config = dict(self.config, exclude=["stand-in/"], substitute={"docs/plan.md": "stand-in/plan.md"})
        out = self.temp / "public"
        public_tree.build(out, "HEAD", config, user="alice")
        self.assertEqual((out / "docs/plan.md").read_text(), "A neutral plan.\n")
        self.assertFalse((out / "stand-in").exists())
        missing = dict(config, substitute={"docs/plan.md": "stand-in/none.md"})
        with self.assertRaises(SystemExit):
            public_tree.build(self.temp / "public2", "HEAD", missing, user="alice")

    def test_build_drops_private_folders_rewrites_text_and_passes_check(self):
        original = public_tree.ROOT
        public_tree.ROOT = self.repo
        self.addCleanup(setattr, public_tree, "ROOT", original)
        config = dict(self.config, replace=dict(self.config["replace"], hostbox="the backup server"))
        out = self.temp / "public"
        removed, changed, _ = public_tree.build(out, "HEAD", config, user="alice")
        public_tree.regenerate_manifest(out)
        self.assertEqual(sorted(removed), ["docs/readiness/notes.md", "prompts/start.md", "qa/run.log"])
        self.assertFalse((out / "qa").exists())
        self.assertEqual((out / "README.md").read_text(), "BeanieKit by someone. Open ~/Code/BeanieKit and a private project.\n")
        self.assertEqual((out / "docs/plan.md").read_text(),
                         "private-project-graybox is a private project folder. Built on the backup server.\n")
        entries = [entry["path"] for entry in json.loads((out / "PACKAGE_MANIFEST.json").read_text())["entries"]]
        self.assertEqual(entries, ["README.md", "Sources/A.swift", "art/icon.png", "docs/plan.md"])
        devnull = open(os.devnull, "w")
        self.addCleanup(devnull.close)
        files = public_tree.tree_files(out)
        self.assertEqual(public_tree.check(files, out, public_tree.personal_patterns(config, user="alice"), show=devnull), 0)
        with self.assertRaises(SystemExit):
            public_tree.build(out, "HEAD", config, user="alice")
        self.assertEqual((self.repo / "README.md").read_text().count("/Users/alice"), 1, "the checkout is never changed")


class ImageMetadataTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.temp = Path(folder.name)

    def test_png_keeps_only_drawing_chunks(self):
        path = self.temp / "art.png"
        path.write_bytes(tiny_png(png_chunk(b"tEXt", b"Author\x00Alice"), png_chunk(b"eXIf", b"MM\x00*"),
                                  png_chunk(b"caBX", b"jumb c2pa"), png_chunk(b"tIME", b"\x07\xea\x0c\x04\x00\x00\x00"),
                                  png_chunk(b"pHYs", b"\x00" * 9)))
        self.assertEqual(image_metadata.metadata_left(path), ["caBX", "eXIf", "tEXt", "tIME"])
        self.assertTrue(image_metadata.strip_file(path))
        kinds = [kind for kind, _ in image_metadata.png_chunks(path.read_bytes())]
        self.assertEqual(kinds, [b"IHDR", b"pHYs", b"IDAT", b"IEND"])
        self.assertEqual(image_metadata.metadata_left(path), [])
        self.assertFalse(image_metadata.strip_file(path), "a clean file is left as it is")

    def test_jpeg_drops_exif_xmp_and_comments(self):
        def segment(marker, data):
            return bytes([0xFF, marker]) + struct.pack(">H", len(data) + 2) + data
        jfif = segment(0xE0, b"JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00")
        data = (b"\xff\xd8" + jfif + segment(0xE1, b"Exif\x00\x00MM") + segment(0xE1, b"http://ns.adobe.com/xap/1.0/\x00<x/>")
                + segment(0xFE, b"made by Alice") + segment(0xDB, b"\x00" * 65) + b"\xff\xda\x00\x02scan\xff\xd9")
        path = self.temp / "photo.jpg"
        path.write_bytes(data)
        self.assertTrue(image_metadata.strip_file(path))
        self.assertEqual(path.read_bytes(), b"\xff\xd8" + jfif + segment(0xDB, b"\x00" * 65) + b"\xff\xda\x00\x02scan\xff\xd9")

    def test_icns_strips_each_png_and_drops_the_table_of_contents(self):
        icon = tiny_png(png_chunk(b"eXIf", b"MM\x00*"))
        entries = b"TOC " + struct.pack(">I", 16) + b"ic10" + struct.pack(">I", len(icon) + 8)
        entries += b"ic10" + struct.pack(">I", len(icon) + 8) + icon
        path = self.temp / "App.icns"
        path.write_bytes(b"icns" + struct.pack(">I", len(entries) + 8) + entries)
        self.assertEqual(image_metadata.metadata_left(path), ["icns metadata"])
        self.assertTrue(image_metadata.strip_file(path))
        data = path.read_bytes()
        self.assertEqual(struct.unpack(">I", data[4:8])[0], len(data))
        self.assertEqual(data[8:12], b"ic10")
        self.assertEqual(data[16:], tiny_png())
        self.assertEqual(image_metadata.metadata_left(path), [])


class PublicRulesTests(unittest.TestCase):
    def test_replacements_keep_the_shape_of_identifiers(self):
        pattern = public_tree.term_pattern("Hush")
        value = public_tree.shaped("a private project")
        self.assertEqual(pattern.sub(value, "storage_review.HUSH_ALLOWED and hush()"),
                         "storage_review.PRIVATE_PROJECT_ALLOWED and private_project()")
        self.assertEqual(pattern.sub(value, "hush-recovery-2026 and the rest of Hush."),
                         "private-project-recovery-2026 and the rest of a private project.")
        self.assertEqual(pattern.sub(value, "open hush.md"), "open private-project.md")
        self.assertEqual(pattern.sub(value, '"hush": {"name": "Hush"}, case "hush":"Hush"'),
                         '"private-project": {"name": "A private project"}, case "private-project":"A private project"')
        server = public_tree.term_pattern("backup server")
        backup = public_tree.shaped("backup server")
        self.assertEqual(server.sub(backup, "Backup server: nightly. Copied to the backup server.\n| Backup server | ok |"),
                         "Backup server: nightly. Copied to the backup server.\n| Backup server | ok |")
        self.assertEqual(public_tree.term_pattern("Gloamfield").sub(public_tree.shaped("a game prototype"), "Ship Gloamfield first."),
                         "Ship a game prototype first.")
        self.assertEqual(public_tree.term_pattern("Gloamfield").sub(public_tree.shaped("a game prototype"), "## Gloamfield\nGloamfield is next."),
                         "## A game prototype\nA game prototype is next.")

    def test_drop_sections_keeps_the_heading_and_the_next_entry(self):
        text = "# Decisions\n\n## Old entry\nkept\n\n## Close-out: backup\nroot@host:/srv\n### detail\nmore\n\n## Next\nkept too\n"
        rule = {"heading": "## Close-out", "note": "_Left out._"}
        self.assertEqual(public_tree.drop_sections(text, [rule]),
                         "# Decisions\n\n## Old entry\nkept\n\n## Close-out: backup\n\n_Left out._\n\n## Next\nkept too\n")
        self.assertFalse(rule["_unused"])

    def test_binary_files_are_scanned_for_terms(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        base = Path(folder.name)
        (base / "font.ttf").write_bytes(b"\x00\x01" + "Made by Alice at HostBox".encode("utf-16-be") + b"\x00")
        (base / "clean.ttf").write_bytes(b"\x00\x01" + "Pixel glyphs".encode("utf-16-be") + b"\x00")
        patterns = public_tree.personal_patterns({"replace": {}, "forbid": ["hostbox"], "exclude": []}, user="nobody")
        out = open(os.devnull, "w")
        self.addCleanup(out.close)
        self.assertEqual(public_tree.check([base / "font.ttf", base / "clean.ttf"], base, patterns, show=out), 1)

    def test_tracked_rules_load_and_name_no_missing_file(self):
        config = public_tree.load_config(Path("/nonexistent.json"), public_tree.RULES)
        self.assertIn("docs/milestones/PRIVACY_REVIEW.md", config["exclude"])
        in_public_copy = not (ROOT / "scripts/public_tree_files").is_dir()  # build leaves the stand-ins out
        for target, source in config["substitute"].items():
            self.assertTrue((ROOT / target).is_file(), target)
            self.assertTrue(in_public_copy or (ROOT / source).is_file(), source)
            self.assertTrue(public_tree.excluded(source, config), "the stand-in itself stays out")
        for rule in config["drop_sections"]:
            self.assertTrue((ROOT / rule["file"]).is_file(), rule["file"])
            self.assertIn(rule["heading"], (ROOT / rule["file"]).read_text())


if __name__ == "__main__":
    unittest.main()
