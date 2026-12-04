"""Type and colour lint for the app sources (polish slice V1 and V6).

No text under 12 pt, no system text styles (.caption, .caption2, .footnote, .subheadline) and no .orange / .red in
macOS/BeanieKit/*.swift. State colours come from BKColor and type from WorkshopType / BKType. The allowlist names the
few lines that only the Classic shell shows (it is being removed); each entry is a file and a fragment of the line.
Adding to it needs a reason.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCES = sorted((ROOT / "macOS/BeanieKit").glob("*.swift"))

SMALL_SIZE = re.compile(r"(?:\.system\(size:|\.custom\([^)]*?size:|fixedSize:)\s*(\d+(?:\.\d+)?)")
SYSTEM_STYLE = re.compile(r"\.(?:caption2?|footnote|subheadline)\b")
STATE_COLOUR = re.compile(r"(?:(?<![\w.])\.|Color\.)(?:orange|red)\b")
# `.caption` alone also names a WorkshopType member (`WorkshopType.caption`); only flag the system styles.
SYSTEM_STYLE_USE = re.compile(r"(?:\.font\(|\.system\(|Font)\s*\.(?:caption2?|footnote|subheadline)\b")

# (file, fragment of the line, reason). Classic-shell-only lines.
ALLOWED = [
    ("WorkshopDashboard.swift", "dashboard.error", "Classic Dashboard"),
    ("TableScreen.swift", 'Text(library.error).foregroundStyle(.red)', "Classic Table list"),
    ("TableScreen.swift", "Your current draft has unsaved edits. Close this list", "Classic Table list"),
    ("TableView.swift", 'color: .red, id: "table.error"', "Classic Table view"),
    ("TableView.swift", 'color: .orange, id: "table.runReason"', "Classic Table view"),
    ("ButlerStageView.swift", "Character artwork unavailable.", "Classic Butler stage sheet"),
    ("BKNotices.swift", "hosted ? BKColor.state(.needsYou) : .orange", "classic branch of the notice"),
]


def violations():
    found = []
    for path in SOURCES:
        if path.name == "BKTheme.swift":
            continue
        for number, line in enumerate(path.read_text().splitlines(), 1):
            if line.lstrip().startswith("//"):
                continue
            problems = []
            for match in SMALL_SIZE.finditer(line):
                if float(match.group(1)) < 12:
                    problems.append("size under 12")
            if SYSTEM_STYLE_USE.search(line):
                problems.append("system text style")
            if STATE_COLOUR.search(line):
                problems.append(".orange/.red")
            if problems:
                found.append((path.name, number, line.strip(), ", ".join(problems)))
    return found


class TypeLintTests(unittest.TestCase):
    def test_no_small_text_system_styles_or_raw_state_colours(self):
        unlisted = [v for v in violations() if not any(v[0] == name and fragment in v[2] for name, fragment, _ in ALLOWED)]
        self.assertEqual(unlisted, [], "\n".join(f"{n}:{i}: {why}: {text[:140]}" for n, i, text, why in unlisted))

    def test_allowlist_has_no_stale_entries(self):
        found = violations()
        stale = [(name, fragment) for name, fragment, _ in ALLOWED
                 if not any(v[0] == name and fragment in v[2] for v in found)]
        self.assertEqual(stale, [], "Remove allowlist entries that no longer match a violation.")

    def test_the_lint_sees_what_it_should(self):
        self.assertTrue(SMALL_SIZE.search('.font(.system(size: 9, design: .monospaced))'))
        self.assertTrue(SYSTEM_STYLE_USE.search('Text("x").font(.caption)'))
        self.assertFalse(SYSTEM_STYLE_USE.search('Text("x").font(WorkshopType.caption)'))
        self.assertTrue(STATE_COLOUR.search("Text(x).foregroundStyle(.orange)"))
        self.assertFalse(STATE_COLOUR.search("TablePalette.red"))


if __name__ == "__main__":
    unittest.main()
