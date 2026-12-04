"""Workbench design tokens (bk2 stage S2): generator in sync, spec values, contrast, bundled fonts."""
import json
import re
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOKENS = json.loads((ROOT / "design/tokens.json").read_text())


def luminance(hex_value):
    def linear(c):
        s = c / 255
        return s / 12.92 if s <= 0.03928 else ((s + 0.055) / 1.055) ** 2.4
    r, g, b = (int(hex_value[i:i + 2], 16) for i in (0, 2, 4))
    return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)


def ratio(a, b):
    la, lb = sorted([luminance(a), luminance(b)], reverse=True)
    return (la + 0.05) / (lb + 0.05)


def hex_of(name):
    if name in TOKENS["colors"]:
        return TOKENS["colors"][name]["hex"]
    return TOKENS["states"][name]["hex"]


class BKThemeTests(unittest.TestCase):
    def test_generated_swift_is_in_sync(self):
        result = subprocess.run([sys.executable, "-B", str(ROOT / "scripts/gen_bk_theme.py"), "--check"], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_spec_colours_and_sizes(self):
        colors = {k: v["hex"] for k, v in TOKENS["colors"].items()}
        for name, value in {"ground": "171A26", "rail": "131521", "surface": "1E2232", "raised": "272C3F", "line": "343A50",
                            "control": "6E7898", "deep": "0B0C12", "ink": "F5EAD4", "ink2": "C3BCAA", "mute": "A9A493",
                            "terminal": "0F1118", "phosphor": "8FE6A0"}.items():
            self.assertEqual(colors[name], value, name)
        states = {k: v["hex"] for k, v in TOKENS["states"].items()}
        self.assertEqual(states, {"needsYou": "E2B44C", "running": "65C9BC", "roundtable": "F08770", "failed": "FF6369",
                                  "done": "9AA0B8", "queued": "9AA0B8", "off": "9AA0B8", "ok": "C3BCAA"})
        self.assertEqual(TOKENS["spacing"], [2, 4, 6, 8, 10, 12, 14, 16, 20, 26])
        layout = TOKENS["layout"]
        self.assertEqual((layout["titleBar"], layout["rail"], layout["threadList"], layout["chatMin"], layout["inspector"], layout["resultPanel"]),
                         (52, 176, 216, 380, 372, 300))
        self.assertEqual((layout["minWindowWidth"], layout["minWindowHeight"]), (980, 700))
        self.assertEqual(TOKENS["type"]["minimum"], 12)
        self.assertEqual((TOKENS["type"]["pixelSmall"], TOKENS["type"]["pixelLarge"]), (20, 30))
        for name, value in TOKENS["type"].items():
            if name != "labelTracking":
                self.assertGreaterEqual(value, 12, name)

    def test_contrast(self):
        c = TOKENS["contrast"]
        for fg in c["text"]:
            for bg in c["textBackgrounds"]:
                self.assertGreaterEqual(ratio(hex_of(fg), hex_of(bg)), c["textMinimum"], f"{fg} on {bg}")
        for fg in c["nonText"]:
            for bg in c["nonTextBackgrounds"]:
                self.assertGreaterEqual(ratio(hex_of(fg), hex_of(bg)), c["nonTextMinimum"], f"{fg} on {bg}")
        # Primary key: ground text on ink fill.
        self.assertGreaterEqual(ratio(hex_of("ground"), hex_of("ink")), 4.5)

    def test_state_words_match_core(self):
        source = (ROOT / "Sources/BeanieKitCore/WorkbenchDesign.swift").read_text()
        for name, entry in TOKENS["states"].items():
            self.assertIn(f'case .{name}: return "{entry["words"]}"', source, name)
            self.assertIn(f"case .{name}: return .{entry['shape']}", source, name)

    def test_fonts_are_bundled_with_licences(self):
        resources = ROOT / "macOS/BeanieKit/Resources"
        swift = (ROOT / "macOS/BeanieKit/BKFonts.swift").read_text()
        files = re.search(r"static let files = \[(.*?)\]", swift, re.S).group(1)
        names = re.findall(r'"([^"]+)"', files)
        self.assertEqual(len(names), 6)
        for name in names:
            path = resources / f"{name}.ttf"
            self.assertTrue(path.is_file(), name)
            self.assertEqual(path.read_bytes(), (ROOT / "docs/bk2/fonts" / f"{name}.ttf").read_bytes(), f"{name} differs from the handoff pack")
        for licence in ["OFL-AtkinsonHyperlegibleNext.txt", "OFL-AtkinsonHyperlegibleMono.txt"]:
            self.assertIn("SIL Open Font License", (resources / licence).read_text())
        # The embedded pixel font stays untouched; the extension is a separate file with its own name.
        self.assertNotIn("BeaniePixel-Regular.ttf", [p.name for p in resources.iterdir()])

    def test_new_app_files_are_flat_and_prefixed(self):
        app = ROOT / "macOS/BeanieKit"
        self.assertEqual([p for p in app.iterdir() if p.is_dir() and p.name != "Resources"], [])
        for path in app.glob("BK*.swift"):
            self.assertTrue(path.name.startswith("BK"), path.name)
        # Fixture scripts rewrite this spelling; new files must not use another one.
        for path in app.glob("BK*.swift"):
            text = path.read_text()
            self.assertNotIn("accessibilityReduceMotion)", text.replace("\\.accessibilityReduceMotion)", ""), path.name)


if __name__ == "__main__":
    unittest.main()
