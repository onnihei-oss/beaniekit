"""Offline tests for scripts/claude_canary.py with a fake Claude CLI; no real CLI, no network."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
CANARY = ROOT / "scripts/claude_canary.py"
SIGNED_IN = dict(loggedIn=True, authMethod="claude.ai", apiProvider="firstParty", subscriptionType="max",
                 email="secret@example.com", loginExpiresAt="2099-01-01T00:00:00.000Z")
REPLY = dict(type="result", subtype="success", is_error=False, num_turns=1, result="OK.",
             usage=dict(input_tokens=12, cache_creation_input_tokens=0, cache_read_input_tokens=0, output_tokens=2), modelUsage={"claude-fixture": {}})


@unittest.skipUnless(sys.platform == "darwin", "needs sandbox-exec")
class ClaudeCanaryTests(unittest.TestCase):
    def fake(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        path = Path(folder.name) / "claude"
        path.write_text("#!/bin/sh\n"
                        'case "$*" in\n'
                        '  *--version*) echo "2.1.330 (Claude Code)";;\n'
                        "  *auth*) echo '%s';;\n"
                        "  *) cat >/dev/null; echo '%s';;\n"
                        "esac\n" % (json.dumps(SIGNED_IN), json.dumps(REPLY)))
        path.chmod(0o755)
        return str(path)

    def run_canary(self, *args):
        done = subprocess.run([sys.executable, "-I", "-B", str(CANARY), *args], capture_output=True, text=True, timeout=120)
        return done.returncode, done.stdout

    def test_refuses_without_the_approval_flag(self):
        code, out = self.run_canary("--binary", self.fake())
        self.assertEqual(code, 2)
        self.assertIn("Not run", out)

    def test_reports_only_the_summary(self):
        code, out = self.run_canary("--binary", self.fake(), "--approved-one-call")
        self.assertEqual(code, 0, out)
        summary = json.loads(out)
        self.assertEqual((summary["version"], summary["signedIn"], summary["plan"]), ("2.1.330", True, "max"))
        self.assertEqual((summary["callOk"], summary["replyIsOk"], summary["model"], summary["tokens"]),
                         (True, True, "claude-fixture", 14))
        self.assertIsNone(summary["error"])
        self.assertGreater(summary["loginEndsInHours"], 0)
        self.assertIsNone(summary["apiErrorStatus"])
        self.assertNotIn("secret@example.com", out)


class CliErrorTests(unittest.TestCase):
    def test_error_reply_reports_its_result_without_personal_text(self):
        sys.path.insert(0, str(ROOT / "scripts"))
        import claude_canary
        raw = {"state": "failed", "stdout": json.dumps({"is_error": True, "result": "Not logged in for a@b.co at /Users/x/.claude"}),
               "stderr": ""}
        self.assertEqual(claude_canary.cli_error(raw, Path("/Users/x")), "Not logged in for <email> at ~/.claude")
        self.assertEqual(claude_canary.cli_error({"state": "failed", "stdout": "", "stderr": "\nError: boom\n"}, Path("/h")),
                         "Error: boom")
        self.assertIsNone(claude_canary.cli_error({"state": "succeeded", "stdout": "{}", "stderr": ""}, Path("/h")))

    def test_expired_sign_in_shows_as_401_and_negative_hours(self):
        sys.path.insert(0, str(ROOT / "scripts"))
        import datetime, claude_canary
        expired = {"state": "failed", "stdout": json.dumps({"is_error": True, "api_error_status": 401, "result": "OAuth token has expired"}), "stderr": ""}
        self.assertEqual(claude_canary.api_error_status(expired), 401)
        self.assertIsNone(claude_canary.api_error_status({"state": "failed", "stdout": "", "stderr": "x"}))
        now = datetime.datetime(2026, 12, 1, 15, 42, tzinfo=datetime.timezone.utc)
        self.assertEqual(claude_canary.hours_left("2026-12-01T14:42:00.000Z", now), -1.0)
        self.assertIsNone(claude_canary.hours_left(None, now))


if __name__ == "__main__":
    unittest.main()
