"""Launcher regressions only; never starts Ollama or a model."""
import importlib.util
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('local_ollama', ROOT / 'scripts/local_ollama.py')
launcher = importlib.util.module_from_spec(spec)
spec.loader.exec_module(launcher)


class LocalOllamaLauncherTests(unittest.TestCase):
    def test_hostile_inherited_options_cannot_enable_cloud_or_redirect_server(self):
        source = {'HOME': '/unchanged/home', 'USER': 'owner', 'LANG': 'en_US.UTF-8',
                  'OLLAMA_HOST': 'https://remote.example', 'OLLAMA_NO_CLOUD': '0',
                  'OLLAMA_MODELS': '/global/models', 'HTTPS_PROXY': 'https://proxy.example',
                  'ANTHROPIC_API_KEY': 'fixture-secret', 'OPENAI_API_KEY': 'fixture-secret',
                  'DYLD_INSERT_LIBRARIES': '/untrusted.dylib', 'PATH': '/untrusted'}
        env = launcher.server_environment(Path('/workspace/local-data/ollama'), source)
        self.assertEqual(env['HOME'], source['HOME'])
        self.assertEqual(env['OLLAMA_HOST'], '127.0.0.1:11434')
        self.assertEqual(env['OLLAMA_NO_CLOUD'], '1')
        self.assertEqual(env['OLLAMA_MODELS'], '/workspace/local-data/ollama/models')
        for key in ('HTTPS_PROXY', 'ANTHROPIC_API_KEY', 'OPENAI_API_KEY', 'DYLD_INSERT_LIBRARIES'):
            self.assertNotIn(key, env)

    def test_missing_or_unrecognized_approval_arguments_never_start_server(self):
        for arguments in ([], ['start'], ['serve', '--unrestricted']):
            p = subprocess.run([sys.executable, '-B', str(ROOT / 'scripts/local_ollama.py'), *arguments],
                               capture_output=True, text=True)
            self.assertNotEqual(p.returncode, 0)
            self.assertIn('Usage:', p.stderr)

    def test_native_real_trial_requires_separate_explicit_flag(self):
        for arguments in ([], ['--approve-small-local-planning-trial', '--retry']):
            p = subprocess.run(['bash', str(ROOT / 'scripts/test-approved-local-trial.sh'), *arguments],
                               capture_output=True, text=True)
            self.assertEqual(p.returncode, 2)
            self.assertIn('One real qwen2.5:3b trial requires', p.stdout)

    def test_redirected_runtime_ancestor_is_rejected_before_global_or_runtime_writes(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / 'repo/scripts').mkdir(parents=True)
            script = root / 'repo/scripts/local_ollama.py'
            script.write_bytes((ROOT / 'scripts/local_ollama.py').read_bytes())
            (root / 'outside/ollama/runtime').mkdir(parents=True)
            sentinel = root / 'outside/ollama/runtime/ollama'
            sentinel.write_text('Do not execute')
            (root / 'repo/local-data').symlink_to(root / 'outside', target_is_directory=True)
            before = sorted(p.relative_to(root / 'outside').as_posix() for p in (root / 'outside').rglob('*'))
            p = subprocess.run([sys.executable, '-B', str(script), 'serve'], capture_output=True, text=True)
            self.assertNotEqual(p.returncode, 0)
            self.assertIn('not installed', p.stderr)
            self.assertEqual(sentinel.read_text(), 'Do not execute')
            self.assertEqual(before, sorted(p.relative_to(root / 'outside').as_posix() for p in (root / 'outside').rglob('*')))


if __name__ == '__main__':
    unittest.main()
