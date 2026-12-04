"""Dependency-free tests for Web Studio's read-only inventory and team config."""
from __future__ import annotations

import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("site_audit", ROOT / "webstudio" / "site_audit.py")
assert spec and spec.loader
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class WebStudioInventoryTest(unittest.TestCase):
    def test_static_page_flags_accessibility_indicators(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "index.html").write_text('<html><head><title>Hello</title></head><body><img src="x.png"><h1>A</h1></body></html>')
            result = module.scan_project(root)
            self.assertEqual(result["source_files"], 1)
            page = result["html_samples"][0]
            self.assertTrue(page["title_element_present"])
            self.assertFalse(page["viewport_present"])
            self.assertEqual(page["images_missing_alt_attribute"], 1)

    def test_no_modification_of_input_files(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            f = root / "index.html"
            f.write_text('<html lang="en"><head><meta name="viewport" content="width=device-width"></head></html>')
            before = f.read_bytes()
            module.scan_project(root)
            self.assertEqual(before, f.read_bytes())
            self.assertEqual(sorted(p.name for p in root.iterdir()), ["index.html"])

    def test_js_framework_from_package(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "package.json").write_text(json.dumps({"name": "site", "dependencies": {"astro": "^5.0.0"}, "scripts": {"build": "astro build"}}))
            report = module.scan_project(root)
            self.assertIn("Astro", report["frameworks_or_tools"])
            self.assertIn("build", report["package_scripts"])

    def test_ignores_vendor_and_build_folders(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "node_modules").mkdir()
            (root / "node_modules" / "index.html").write_text('<html></html>')
            (root / "dist").mkdir()
            (root / "dist" / "page.html").write_text('<html></html>')
            self.assertEqual(module.scan_project(root)["files_scanned"], 0)

    def test_handles_invalid_package(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "package.json").write_text('{invalid')
            report = module.scan_project(root)
            self.assertTrue(report["errors"])

    def test_missing_path_is_error(self):
        with tempfile.TemporaryDirectory() as folder:
            with self.assertRaises(ValueError):
                module.scan_project(Path(folder) / "not-existent")

    def test_web_team_config_roles(self):
        config = json.loads((ROOT / "configs" / "web_team.json").read_text())
        self.assertEqual(config["version"], 1)
        ids = {a["id"] for a in config["agents"]}
        self.assertTrue(set(config["modes"]["quick"]).issubset(ids))
        self.assertTrue(set(config["modes"]["deep"]).issubset(ids))

    def test_skills_have_valid_frontmatter(self):
        paths = list((ROOT / "skills").glob("web-*/SKILL.md"))
        self.assertEqual(len(paths), 6)
        for path in paths:
            contents = path.read_text()
            self.assertTrue(contents.startswith("---\nname: "), path.name)
            self.assertIn("\ndescription: ", contents)


if __name__ == "__main__":
    unittest.main()
