"""Low-cost structural regression tests for the reproducible project handoff."""
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'scripts'))
import preflight


class HandoffTests(unittest.TestCase):
    def test_existing_project_package_passes(self):
        result = preflight.check(ROOT)
        self.assertTrue(result['ok'], '\n'.join(result['errors']))

    def test_missing_required_file_is_reported(self):
        with tempfile.TemporaryDirectory() as name:
            result = preflight.check(Path(name))
            self.assertFalse(result['ok'])
            self.assertTrue(any('missing required file' in error for error in result['errors']))

    def test_prompt_has_no_auto_prune_instruction(self):
        path = ROOT / 'prompts/START_IN_CHATGPT_WORK.md'
        if not (ROOT / 'prompts').is_dir():
            self.skipTest('the public tree has no private prompts (D4)')
        prompt = path.read_text()
        self.assertIn('Never auto-delete', prompt)
        self.assertIn('Do not merely rewrite the proposal', prompt)

    def test_known_configuration_never_contains_real_credentials(self):
        for file in (ROOT / 'configs').glob('*.json'):
            content = file.read_text().lower()
            self.assertNotIn('api_key=', content, file.name)
            self.assertNotIn('password=', content, file.name)


if __name__ == '__main__':
    unittest.main()
