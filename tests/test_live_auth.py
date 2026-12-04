from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "roundtable"))
import live_service as live


class CodexAuthTests(unittest.TestCase):
    def check(self, stdout, stderr="", state="succeeded"):
        live.check_auth("codex", {"state": state, "stdout": stdout, "stderr": stderr})

    def test_chatgpt_login_passes_whatever_the_case_and_spacing(self):
        self.check("Logged in using ChatGPT\n")
        self.check("", "  logged   in using chatgpt ")

    def test_api_key_login_is_refused_by_name(self):
        with self.assertRaisesRegex(live.LiveError, "API key"):
            self.check("Logged in using an API key - sk-***")

    def test_not_signed_in_says_how_to_sign_in(self):
        with self.assertRaisesRegex(live.LiveError, "codex login"):
            self.check("Not logged in")

    def test_unknown_text_points_at_a_cli_change(self):
        with self.assertRaisesRegex(live.LiveError, "may have changed"):
            self.check("Signed in via ChatGPT workspace")

    def test_failed_or_late_check_still_fails_first(self):
        with self.assertRaisesRegex(live.LiveError, "deadline"):
            self.check("Logged in using ChatGPT", state="failed")


if __name__ == "__main__":
    unittest.main()
