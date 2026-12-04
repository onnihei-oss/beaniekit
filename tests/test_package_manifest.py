"""The UI fixture manifest must list exactly the files Git tracks."""
import json
import shutil
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


@unittest.skipUnless(shutil.which('git') and (ROOT / '.git').exists(), 'needs a Git checkout')
class PackageManifestTests(unittest.TestCase):
    def test_manifest_matches_tracked_files(self):
        result = subprocess.run(['python3', '-B', str(ROOT / 'scripts/update_package_manifest.py'), '--check'],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_engine_files_the_app_needs_are_listed(self):
        paths = {e['path'] for e in json.loads((ROOT / 'PACKAGE_MANIFEST.json').read_text())['entries']}
        for needed in ['guardian/storage_batch_cli.py', 'guardian/storage_batch.py', 'guardian/storage_review.py',
                       'guardian/storage_move.py', 'roundtable/api_turn.py', 'scripts/process_host.py',
                       'Package.swift', 'toolbox/audit.py']:
            self.assertIn(needed, paths)

    def test_no_ignored_or_local_state_is_listed(self):
        paths = [e['path'] for e in json.loads((ROOT / 'PACKAGE_MANIFEST.json').read_text())['entries']]
        for prefix in ['local-data/', 'local-config/', '.build/', '.claude/worktrees/', 'outputs/']:
            self.assertFalse([p for p in paths if p.startswith(prefix)], prefix)


if __name__ == '__main__':
    unittest.main()
