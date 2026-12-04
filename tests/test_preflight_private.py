import importlib.util
from pathlib import Path
import shutil
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('preflight', ROOT / 'scripts' / 'preflight.py')
preflight = importlib.util.module_from_spec(spec)
spec.loader.exec_module(preflight)


class PrivatePromptsTests(unittest.TestCase):
    def tree(self, with_prompts):
        base = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, base)
        for relative in preflight.REQUIRED_FILES:
            (base / relative).parent.mkdir(parents=True, exist_ok=True)
            (base / relative).write_text('x')
        if with_prompts:
            (base / 'prompts').mkdir()
        return base

    def missing(self, root):
        return [f for f in preflight.check(root)['errors'] if f.startswith('missing required file: prompts/')]

    def test_a_tree_without_prompts_does_not_need_them(self):
        self.assertEqual(self.missing(self.tree(False)), [])

    def test_a_checkout_with_prompts_needs_all_of_them(self):
        self.assertEqual(len(self.missing(self.tree(True))), len(preflight.PRIVATE_FILES))


if __name__ == '__main__':
    unittest.main()
