import importlib.util
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def load_module(relative_path, name):
    spec = importlib.util.spec_from_file_location(name, ROOT / relative_path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


audit = load_module('toolbox/audit.py', 'beaniekit_audit')
linker = load_module('scripts/link_shared_skills.py', 'beaniekit_linker')


class BeanieKitToolboxTests(unittest.TestCase):
    def test_original_mac_audit_bundled(self):
        audit_script = ROOT / 'scripts' / 'mac-ai-workstation-audit.sh'
        self.assertTrue(audit_script.is_file())
        self.assertIn('macOS', audit_script.read_text())
        self.assertIn('CLI availability', audit_script.read_text())
        self.assertIn('Local Ollama models', audit_script.read_text())

    def test_all_required_areas_are_catalogued(self):
        data = json.loads((ROOT / 'configs' / 'integrations.json').read_text())
        names = {v['name'] for v in data['items']}
        required = {'Claude Code', 'Codex CLI', 'Godot MCP', 'Blender MCP',
                    'Context7', 'Serena', 'Playwright MCP', 'Chrome DevTools MCP',
                    'clangd-lsp', 'pyright-lsp', 'hookify', 'pr-review-toolkit',
                    'build-web-apps', 'build-macos-apps', 'codex-security', 'superpowers',
                    'Restic', 'Rclone', 'Ollama', 'qwen3.5:9b', 'qwen3.8:27b',
                    'Lighthouse CI', 'axe-core Playwright', 'JUCE' }
        # JUCE is a framework with tests in skill, not a separate installed CLI.
        required.remove('JUCE')
        self.assertFalse(required - names, required - names)
        ids = [v['id'] for v in data['items']]
        self.assertEqual(len(ids), len(set(ids)))
        self.assertGreaterEqual(len(ids), 90)
        self.assertEqual('audit_only_no_external_installation', data['safe_default'])

    def test_bundled_skills_are_discoverable(self):
        names = linker.skill_names()
        self.assertEqual(len(names), 23)
        for name in ('roundtable-facilitator', 'godot-gameplay', 'godot-visual-review',
                     'juce-dsp', 'audio-ml-lab', 'plugin-release', 'macos-swiftui-app',
                     'multi-file-implementation', 'build-evidence-review', 'review-and-handoff', 'web-art-direction', 'web-release', 'storage-guardian'):
            self.assertIn(name, names)
        for name in names:
            content = (ROOT / 'skills' / name / 'SKILL.md').read_text()
            self.assertTrue(content.startswith('---\n'))
            self.assertIn('description:', content)
            self.assertGreater(len(content), 200)

    def test_default_preview_does_not_write_files(self):
        with tempfile.TemporaryDirectory() as td:
            home = Path(td)
            results = linker.link_skills(home=home, selected=['godot-gameplay'])
            self.assertEqual(len(results), 2)
            self.assertEqual({r['status'] for r in results}, {'would-create-link'})
            self.assertEqual(list(home.iterdir()), [])

    def test_approved_link_only_creates_missing_links(self):
        with tempfile.TemporaryDirectory() as td:
            home = Path(td)
            first = linker.link_skills(home=home, apply=True, selected=['audio-ml-lab'])
            self.assertTrue(all(r['status'] == 'linked' for r in first))
            self.assertTrue((home/'.claude/skills/audio-ml-lab/SKILL.md').is_file())
            self.assertTrue((home/'.agents/skills/audio-ml-lab/SKILL.md').is_file())
            again = linker.link_skills(home=home, apply=True, selected=['audio-ml-lab'])
            self.assertTrue(all(r['status'] == 'already-linked' for r in again))

    def test_apply_does_not_overwrite_conflicts(self):
        with tempfile.TemporaryDirectory() as td:
            home = Path(td)
            conflict = home / '.claude/skills/godot-gameplay'
            conflict.mkdir(parents=True)
            (conflict/'SKILL.md').write_text('MY OWN SKILL!')
            results = linker.link_skills(home=home, apply=True, selected=['godot-gameplay'])
            statuses = {(r['agent'],r['status']) for r in results}
            self.assertIn(('claude','conflict-existing-path'),statuses)
            self.assertIn(('codex','linked'),statuses)
            self.assertEqual((conflict/'SKILL.md').read_text(),'MY OWN SKILL!')

    def test_readonly_audit_does_not_modify_home(self):
        with tempfile.TemporaryDirectory() as td:
            home = Path(td)
            result = audit.inventory(home=home)
            self.assertTrue(result['read_only'])
            self.assertEqual(result['counts']['bundled_skill'], 23)
            self.assertEqual(list(home.iterdir()), [])
            all_mcp = [i for i in result['items'] if i['category'] in ('mcp','claude_plugin','codex_plugin')]
            self.assertTrue(all(i['state']=='not-verified' for i in all_mcp))

    def test_output_of_json_cli_is_machine_readable(self):
        with tempfile.TemporaryDirectory() as td:
            p = subprocess.run([sys.executable, str(ROOT/'toolbox/audit.py'), '--json', '--home', td],
                               text=True,capture_output=True,check=True,timeout=10)
            output=json.loads(p.stdout)
            self.assertGreaterEqual(output['integration_count'],90)
            self.assertTrue(output['read_only'])

    def test_project_profiles_match_skill_names(self):
        data=json.loads((ROOT/'configs/project_profiles.json').read_text())
        self.assertIn('beaniekit', data['profiles'])
        self.assertGreaterEqual(len(data['profiles']), 5)
        for profile in data['profiles'].values():
            self.assertTrue(profile['skills'])
            for skill in profile['skills']:
                self.assertIn(skill, linker.skill_names())
            self.assertTrue(profile['review_gate'])

    def test_desktop_app_alternate_bundle_is_detected(self):
        with tempfile.TemporaryDirectory() as temporary:
            home = Path(temporary)
            (home / "Applications" / "Logic Pro Creator Studio.app").mkdir(parents=True)
            catalog = home / "catalog.json"
            catalog.write_text(json.dumps({"schema_version": 1, "items": [{
                "id": "logic-fixture", "name": "Logic Fixture", "category": "desktop_app",
                "area": "audio", "priority": "core", "purpose": "test",
                "mac_app_bundles": ["Missing Fixture.app", "Logic Pro Creator Studio.app"]}]}))
            result = audit.inventory(catalog, home=home)
            self.assertEqual(result["items"][0]["state"], "found-in-standard-app-folder")

    def test_native_toolbox_screen_is_included(self):
        source=(ROOT/'macOS/BeanieKit/BeanieKitApp.swift').read_text()
        registry=(ROOT/'macOS/BeanieKit/BKScreenRegistry.swift').read_text()
        self.assertIn('case .toolbox: ToolboxView()', registry)
        self.assertNotIn('case .toolbox: PlaceholderPage', registry)
        self.assertIn('struct ToolboxView: View', source)
        self.assertIn('Preview skill links', source)
        self.assertIn('command: .toolbox(', source)
        self.assertNotIn('case .toolbox: PlaceholderPage', source)

if __name__ == '__main__':
    unittest.main()
