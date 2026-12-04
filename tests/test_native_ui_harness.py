"""Portable checks for a no-provider UI test harness; no GUI or model calls."""
import contextlib
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]

class NativeUIHarnessTests(unittest.TestCase):
    def test_creative_fixture_preserves_code_but_does_not_duplicate_historical_evidence(self):
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory)
            repo,work=self.generate(root,'--creative-fixture')
            evidence=repo/'qa/old-recording.bin';evidence.parent.mkdir();evidence.write_bytes(b'RETAIN ORIGINAL EVIDENCE')
            manifest=json.loads((repo/'PACKAGE_MANIFEST.json').read_text())
            manifest['entries'].append({'path':'qa/old-recording.bin'})
            (repo/'PACKAGE_MANIFEST.json').write_text(json.dumps(manifest))
            fresh=root/'second fixture'
            subprocess.run([sys.executable,'-B',str(ROOT/'tests/NativeUI/make_project.py'),'--repo',str(repo),'--work',str(fresh),'--creative-fixture'],check=True,capture_output=True)
            self.assertEqual(evidence.read_bytes(),b'RETAIN ORIGINAL EVIDENCE')
            fixture=fresh/'xcode fixture workspace'
            self.assertFalse((fixture/'qa').exists())
            self.assertTrue((fixture/'roundtable/live_service.py').exists())
            self.assertIn('LOCAL UI FIXTURE refuses',(fixture/'roundtable/live_service.py').read_text())

    def test_preview_harness_keeps_exact_four_version_asset_sets_and_refuses_hybrids(self):
        for version in [1,2,3,4,5,6,7,True,'3']:
            with self.subTest(version=version),tempfile.TemporaryDirectory() as directory:
                root=Path(directory);candidate=root/'Candidate';candidate.mkdir()
                names=['UIWorkerPreview.app/Contents/MacOS/UIWorkerPreview','UIWorkerPreview.app/Contents/Info.plist','UIWorkerPreview.app/Contents/Resources/Butler.png']
                if type(version) is int and version>=2:names+=['UIWorkerPreview.app/Contents/Resources/'+n for n in ['ButlerThinking-v2.png','ButlerWave-v2.png','ButlerGreeting-v3.png']]
                if type(version) is int and version>=3:names+=['UIWorkerPreview.app/Contents/Resources/ButlerGreeting-v4.png']
                files={}
                for name in names:
                    p=candidate/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(b'INERT HARNESS FIXTURE; never launched');files[name]=hashlib.sha256(p.read_bytes()).hexdigest()
                receipt=candidate/'build-receipt.json';receipt.write_text(json.dumps(dict(version=version,files=files)))
                if type(version) is not int or version not in [1,2,3,4,5,6]:
                    with self.assertRaises(subprocess.CalledProcessError):self.generate(root,'--ui-worker-preview',str(candidate))
                    continue
                _,work=self.generate(root,'--ui-worker-preview',str(candidate))
                project=(work/'NativeUI.xcodeproj/project.pbxproj').read_text()
                self.assertEqual('ButlerGreeting-v4.png' in project,version in [3,4,5,6])
                if version in [3,4,5,6]:
                    files.pop('UIWorkerPreview.app/Contents/Resources/ButlerGreeting-v4.png')
                    receipt.write_text(json.dumps(dict(version=version,files=files)))
                    other=root/'Hybrid';other.mkdir()
                    with self.assertRaises(subprocess.CalledProcessError):self.generate(other,'--ui-worker-preview',str(candidate))
    def generate(self, folder, *extra):
        repo = folder / "O'BeanieKit café"
        (repo / 'roundtable').mkdir(parents=True)
        (repo / 'PACKAGE_MANIFEST.json').write_text(json.dumps({'entries': [{'path': 'roundtable/live_service.py'}, {'path': 'roundtable/team_turn.py'}]}))
        (repo / 'roundtable/live_service.py').write_bytes((ROOT / 'roundtable/live_service.py').read_bytes())
        (repo / 'roundtable/team_turn.py').write_bytes((ROOT / 'roundtable/team_turn.py').read_bytes())
        if '--guardian-lab-fixture' in extra:
            (repo/'guardian').mkdir(); (repo/'guardian/fixture_archive.py').write_bytes((ROOT/'guardian/fixture_archive.py').read_bytes())
        if '--archive-plans-fixture' in extra or '--guardian-copy-fixture' in extra or '--guardian-restore-fixture' in extra or '--guardian-failure-fixture' in extra:
            (repo/'guardian').mkdir(exist_ok=True); (repo/'guardian/archive_plan.py').write_bytes((ROOT/'guardian/archive_plan.py').read_bytes())
        if '--guardian-copy-fixture' in extra or '--guardian-restore-fixture' in extra or '--guardian-failure-fixture' in extra:
            (repo/'guardian/copy_plan.py').write_bytes((ROOT/'guardian/copy_plan.py').read_bytes())
        if '--guardian-restore-fixture' in extra or '--guardian-failure-fixture' in extra:
            (repo/'guardian/restore_plan.py').write_bytes((ROOT/'guardian/restore_plan.py').read_bytes())
        if '--creative-fixture' in extra:
            for name in ['creative/work_build.py','skills/multi-file-implementation/SKILL.md','skills/build-evidence-review/SKILL.md']:
                dest=repo/name;dest.parent.mkdir(parents=True,exist_ok=True);dest.write_bytes((ROOT/name).read_bytes())
        work = folder / 'UI café'
        subprocess.run([sys.executable, '-B', str(ROOT / 'tests/NativeUI/make_project.py'),
                        '--repo', str(repo), '--work', str(work), *extra], check=True, capture_output=True)
        return repo.resolve(), work.resolve()
    def test_creative_candidate_is_separate_bundles_art_and_blocks_real_providers(self):
        with tempfile.TemporaryDirectory() as directory:
            _, work = self.generate(Path(directory), '--creative-fixture')
            project = (work/'NativeUI.xcodeproj/project.pbxproj').read_text()
            self.assertIn('local.beaniekit.creative-acceptance', project)
            self.assertIn('.build/creative-fixture/BeanieKit', project)
            self.assertIn('BeanieKit_BeanieKit.bundle', project)
            self.assertNotIn('cp .build/debug/BeanieKit ', (ROOT/'scripts/test-creative-ui.sh').read_text())
            self.assertIn('LOCAL UI FIXTURE refuses real team turns', (work/'xcode fixture workspace/roundtable/team_turn.py').read_text())
            self.assertIn('test70HarriDockIsAtRestAfterQuitAndReopen', (work/'NativeScreenTests.swift').read_text())
        for mode in ['--guardian-lab-fixture', '--auto-team-fixture', '--approve-codex-auto-team-trial', '--approve-small-local-planning-trial']:
            with tempfile.TemporaryDirectory() as directory:
                with self.assertRaises(subprocess.CalledProcessError): self.generate(Path(directory), '--creative-fixture', mode)

    def test_ui_worker_fixture_and_real_trial_are_separate_with_default_denial(self):
        for mode in ['--ui-worker-fixture', '--approve-ui-worker-trial']:
            with tempfile.TemporaryDirectory() as directory:
                _, work = self.generate(Path(directory), mode)
                project=(work/'NativeUI.xcodeproj/project.pbxproj').read_text()
                self.assertIn('.build/ui-worker-fixture/BeanieKit', project)
                self.assertIn('.build/ui-worker-candidate/debug/BeanieKit_BeanieKit.bundle', project)
                self.assertIn('local.beaniekit.ui-worker-acceptance', project)
                self.assertIn('LOCAL UI FIXTURE refuses real team turns', (work/'xcode fixture workspace/roundtable/team_turn.py').read_text())
                self.assertIn('test01ExactWorkerApprovalPatchBuildNativePreviewAndQuitReopen', (work/'NativeScreenTests.swift').read_text())
            for other in ['--creative-fixture', '--auto-team-fixture', '--guardian-lab-fixture', '--approve-ui-worker-trial' if mode=='--ui-worker-fixture' else '--ui-worker-fixture']:
                with tempfile.TemporaryDirectory() as directory:
                    with self.assertRaises(subprocess.CalledProcessError): self.generate(Path(directory), mode, other)
        ordinary=(ROOT/'scripts/test-ui-worker-ui.sh').read_text()
        self.assertNotIn('prepare_approved_ui_worker.py', ordinary)
        self.assertNotIn('make-dev-app.sh', ordinary)
        approved=(ROOT/'scripts/test-approved-ui-worker.sh').read_text()
        self.assertIn('--approve-one-ui-worker-call', approved)

    def test_ui_worker_real_scope_is_exact_and_one_use_without_model_calls(self):
        scope_path=ROOT/'tests/NativeUI/ui_worker_trial_scope.py'
        module={};exec(scope_path.read_text(), module)
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory).resolve();helper=root/'roundtable/team_turn.py';helper.parent.mkdir();helper.write_text('fixture')
            prompt='UI_WORKER_EXACT_TEST_PROMPT'
            scope={'model':'gpt-approved-fixture','executable':'/usr/bin/false','promptSHA256':hashlib.sha256(prompt.encode()).hexdigest()}
            (root/'ui-worker-trial-scope.json').write_text(json.dumps(scope))
            class Refused(Exception): pass
            class Live:
                LiveError=Refused
                @staticmethod
                def request_deadline(value, maximum):
                    if value.get('deadlineNanoseconds')!=123 or value.get('bootSessionID')!='fixture-boot': raise Refused('Invalid frozen fixture deadline')
            namespace={'Path':Path,'json':json,'hashlib':hashlib,'os':__import__('os'),'live':Live,'__file__':str(helper)}
            exec(module['SOURCE'],namespace);authorize=namespace['authorize_ui_worker_trial']
            request={'version':1,'provider':'codex','model':scope['model'],'executable':scope['executable'],'timeout':60,'prompt':prompt,'deadlineNanoseconds':123,'bootSessionID':'fixture-boot'}
            for key,value in [('model','gpt-other'),('provider','claude'),('executable','/usr/bin/true'),('prompt',prompt+' changed'),('timeout',59),('deadlineNanoseconds',False),('bootSessionID','old-boot'),('api_key','not permitted')]:
                with self.assertRaises(Refused): authorize({**request,key:value})
                self.assertFalse((root/'ui-worker-trial-consumed').exists())
            authorize(request)
            self.assertEqual((root/'ui-worker-trial-consumed').read_text(),scope['promptSHA256'])
            with self.assertRaises(FileExistsError):authorize(request)

    def test_real_local_trial_is_absent_from_default_suite_and_explicitly_separate(self):
        for approved in (False, True):
            with tempfile.TemporaryDirectory() as directory:
                _, work = self.generate(Path(directory), *(['--approve-small-local-planning-trial'] if approved else []))
                source = (work / 'NativeScreenTests.swift').read_text()
                self.assertEqual('func testOneExplicitlyApprovedLocalQuestion' in source, approved)
                self.assertEqual('func test09LocalReadiness' in source, not approved)
    def test_guardian_candidate_is_separate_and_all_provider_turns_are_blocked(self):
        with tempfile.TemporaryDirectory() as directory:
            repo, work = self.generate(Path(directory), '--guardian-lab-fixture')
            self.assertIn('test01HelpExactApprovalHealthyRestoreOwnerReviewAndQuitReopen', (work/'NativeScreenTests.swift').read_text())
            project=(work/'NativeUI.xcodeproj/project.pbxproj').read_text()
            self.assertIn('local.beaniekit.guardian-acceptance',project)
            self.assertIn('.build/guardian-candidate/debug/BeanieKit',project)
            self.assertNotIn('.build/debug/BeanieKit',project)
            self.assertIn('LOCAL UI FIXTURE refuses real team turns',(work/'xcode fixture workspace/roundtable/team_turn.py').read_text())
            self.assertIn('ui-copy-delay',(work/'xcode fixture workspace/guardian/fixture_archive.py').read_text())
            self.assertFalse((work/'xcode fixture workspace/ui-copy-delay').exists())
            self.assertTrue((work/'guardian interruption fixture workspace/ui-copy-delay').is_file())
            self.assertIn('LOCAL UI FIXTURE refuses real team turns',(work/'guardian interruption fixture workspace/roundtable/team_turn.py').read_text())
            self.assertIn(str(work/'guardian interruption fixture workspace'),(work/'NativeScreenTests.swift').read_text())
            self.assertNotIn('try Data("test only"',(work/'NativeScreenTests.swift').read_text())
        for other in ['--auto-team-fixture','--approve-codex-auto-team-trial','--approve-mixed-auto-team-trial','--approve-small-local-planning-trial']:
            with tempfile.TemporaryDirectory() as directory:
                with self.assertRaises(subprocess.CalledProcessError): self.generate(Path(directory),'--guardian-lab-fixture',other)

    def test_saved_plan_mode_has_own_samples_visible_clock_notice_and_no_provider_routes(self):
        with tempfile.TemporaryDirectory() as directory:
            _, work = self.generate(Path(directory),'--archive-plans-fixture')
            source=(work/'NativeScreenTests.swift').read_text()
            self.assertIn('test01ScanReviewSaveQuitReopenAndExplicitMatchingCheck',source)
            self.assertIn(str(work/'Archive plan sample data'),source)
            self.assertNotIn('__GUARDIAN_PLAN_SAMPLES__',source)
            backend=(work/'xcode fixture workspace/guardian/archive_plan.py').read_text()
            self.assertIn('SAMPLE TIMELINE:',backend)
            self.assertIn('LOCAL UI FIXTURE refuses real team turns',(work/'xcode fixture workspace/roundtable/team_turn.py').read_text())
            sample=work/'Archive plan sample data'
            self.assertTrue((sample/'Capture samples/Game/project.godot').is_file())
            self.assertTrue((sample/'Capture samples/shortcut.mp4').is_symlink())
            self.assertEqual((sample/'Capture samples/session-old.mp4').stat().st_size,2*1024*1024)
            project=(work/'NativeUI.xcodeproj/project.pbxproj').read_text()
            self.assertIn('local.beaniekit.guardian-plan-acceptance',project)
            self.assertIn('.build/guardian-candidate/debug/BeanieKit',project)
        for mode in ['--guardian-lab-fixture','--auto-team-fixture','--approve-mixed-auto-team-trial','--approve-codex-auto-team-trial']:
            with tempfile.TemporaryDirectory() as directory:
                with self.assertRaises(subprocess.CalledProcessError):self.generate(Path(directory),'--archive-plans-fixture',mode)

    def test_unicode_swift_path_and_apostrophe_shell_path(self):
        with tempfile.TemporaryDirectory() as directory:
            repo, work = self.generate(Path(directory))
            swift = (work / 'NativeScreenTests.swift').read_text()
            self.assertIn(json.dumps(str(work / 'xcode fixture workspace'), ensure_ascii=False), swift)
            self.assertNotIn('\\u00', swift)
            project = (work / 'NativeUI.xcodeproj/project.pbxproj').read_text()
            encoded = re.search(r'shellScript = ("(?:\\.|[^"\\])*");', project).group(1)
            command = json.loads(encoded).splitlines()[1]
            self.assertEqual(shlex.split(command), ['cp', str(repo / '.build/debug/BeanieKit'), '$TARGET_BUILD_DIR/$EXECUTABLE_PATH'])
    def test_copy_fixture_keeps_real_providers_blocked_and_only_delays_generated_target(self):
        with tempfile.TemporaryDirectory() as directory:
            _, work = self.generate(Path(directory),'--guardian-copy-fixture')
            source=(work/'NativeScreenTests.swift').read_text()
            self.assertIn('test01ApprovalCancelThenCopyVerifyAndNormalQuitReopen',source)
            self.assertIn(str(work/'Archive plan sample data'),source)
            self.assertIn('SAMPLE TIMELINE:',(work/'xcode fixture workspace/guardian/archive_plan.py').read_text())
            backend=(work/'xcode fixture workspace/guardian/copy_plan.py').read_text()
            self.assertIn("endswith('/Interrupted copy target')",backend)
            self.assertNotIn('time.sleep(20)',(ROOT/'guardian/copy_plan.py').read_text())
            self.assertEqual(list((work/'Archive plan sample data/Healthy copy target').iterdir()),[])
            self.assertIn('LOCAL UI FIXTURE refuses real team turns',(work/'xcode fixture workspace/roundtable/team_turn.py').read_text())
            self.assertIn('local.beaniekit.guardian-copy-acceptance',(work/'NativeUI.xcodeproj/project.pbxproj').read_text())
        for mode in ['--archive-plans-fixture','--guardian-lab-fixture','--approve-mixed-auto-team-trial']:
            with tempfile.TemporaryDirectory() as directory:
                with self.assertRaises(subprocess.CalledProcessError):self.generate(Path(directory),'--guardian-copy-fixture',mode)
    def test_restore_fixture_is_separate_with_no_live_routes_or_production_delay(self):
        with tempfile.TemporaryDirectory() as directory:
            _,work=self.generate(Path(directory),'--guardian-restore-fixture')
            source=(work/'NativeScreenTests.swift').read_text()
            self.assertIn('test01CancelFreshApprovalRestoreWithoutOriginalsAndQuitReopen',source)
            self.assertIn(str(work/'Archive plan sample data'),source)
            self.assertIn('SAMPLE TIMELINE:',(work/'xcode fixture workspace/guardian/archive_plan.py').read_text())
            self.assertIn("endswith('/Interrupted recovery target')",(work/'xcode fixture workspace/guardian/restore_plan.py').read_text())
            self.assertNotIn('time.sleep(20)',(ROOT/'guardian/restore_plan.py').read_text())
            self.assertIn('LOCAL UI FIXTURE refuses real team turns',(work/'xcode fixture workspace/roundtable/team_turn.py').read_text())
            self.assertEqual(list((work/'Archive plan sample data/Healthy recovery target').iterdir()),[])
            self.assertIn('local.beaniekit.guardian-restore-acceptance',(work/'NativeUI.xcodeproj/project.pbxproj').read_text())
        for mode in ['--guardian-copy-fixture','--archive-plans-fixture','--guardian-lab-fixture','--approve-mixed-auto-team-trial']:
            with tempfile.TemporaryDirectory() as directory:
                with self.assertRaises(subprocess.CalledProcessError):self.generate(Path(directory),'--guardian-restore-fixture',mode)
    def test_failure_fixture_writes_before_fault_and_preserves_native_provider_boundary(self):
        with tempfile.TemporaryDirectory() as directory:
            _,work=self.generate(Path(directory),'--guardian-failure-fixture')
            code=(work/'xcode fixture workspace/guardian/copy_plan.py').read_text()
            self.assertIn('SAMPLE ONLY: bytes above were really written',code)
            self.assertIn("endswith('/Disk full copy target')",code)
            self.assertIn('test03QuitAfterRealRestorePrefixNeverResumesOrRepairs',(work/'NativeScreenTests.swift').read_text())
            self.assertNotIn('Injected sample disk full',(ROOT/'guardian/copy_plan.py').read_text())
            self.assertIn('LOCAL UI FIXTURE refuses real team turns',(work/'xcode fixture workspace/roundtable/team_turn.py').read_text())
            self.assertIn('local.beaniekit.guardian-failure-acceptance',(work/'NativeUI.xcodeproj/project.pbxproj').read_text())
            self.assertEqual(sum(p.stat().st_size for p in (work/'Archive plan sample data/Healthy capture samples').rglob('*.mp4')),64*1024*1024)
        for mode in ['--guardian-restore-fixture','--guardian-copy-fixture','--approve-mixed-auto-team-trial','--approve-codex-auto-team-trial','--approve-small-local-planning-trial']:
            with tempfile.TemporaryDirectory() as directory:
                with self.assertRaises(subprocess.CalledProcessError):self.generate(Path(directory),'--guardian-failure-fixture',mode)

    def test_fixture_helper_refuses_live_paths_before_execution(self):
        with tempfile.TemporaryDirectory() as directory:
            _, work = self.generate(Path(directory))
            helper = work / 'xcode fixture workspace/roundtable/live_service.py'
            spec = importlib.util.spec_from_file_location('ui_fixture_service', helper)
            module = importlib.util.module_from_spec(spec); spec.loader.exec_module(module)
            for index, paths in enumerate([('/existing/live/claude', '/usr/bin/false'), ('/usr/bin/false', '/usr/bin/false')]):
                run = work / str(index); run.mkdir()
                data = {'claude': paths[0], 'codex': paths[1]}
                request = run / 'request.json'; raw = json.dumps(data).encode(); request.write_bytes(raw)
                argv = ['fixture', '--request', str(request), '--approved-sha256', hashlib.sha256(raw).hexdigest()]
                with patch.object(sys, 'argv', argv), patch.object(module, 'execute', return_value={'state': 'failed', 'callsStarted': 0}) as execute, contextlib.redirect_stdout(io.StringIO()):
                    code = module.main()
                self.assertEqual(code, 1 if index == 0 else 0)
                self.assertEqual(execute.call_count, index)

    def test_codex_live_trial_is_separate_and_modes_cannot_be_combined(self):
        for approved in (False, True):
            with tempfile.TemporaryDirectory() as directory:
                _, work = self.generate(Path(directory), *(['--approve-codex-auto-team-trial'] if approved else []))
                source = (work / 'NativeScreenTests.swift').read_text()
                helper = (work / 'xcode fixture workspace/roundtable/team_turn.py').read_text()
                self.assertEqual('func testOneExplicitlyApprovedCodexAutoTeam' in source, approved)
                self.assertEqual('authorize_codex_trial(request,file.parent)' in helper, approved)
                self.assertEqual('LOCAL UI FIXTURE refuses real team turns' in helper, not approved)
        with tempfile.TemporaryDirectory() as directory:
            with self.assertRaises(subprocess.CalledProcessError):
                self.generate(Path(directory), '--approve-codex-auto-team-trial', '--auto-team-fixture')
    def test_default_team_helper_stops_before_any_real_execution(self):
        with tempfile.TemporaryDirectory() as directory:
            _, work = self.generate(Path(directory))
            helper = work / 'xcode fixture workspace/roundtable/team_turn.py'
            spec = importlib.util.spec_from_file_location('blocked_ui_team', helper)
            module = importlib.util.module_from_spec(spec)
            with patch.object(sys, 'path', [str(ROOT / 'roundtable'), *sys.path]): spec.loader.exec_module(module)
            run = work / 'blocked'; run.mkdir(); request = run / 'request.json'; raw = b'{}'; request.write_bytes(raw)
            with patch.object(sys, 'argv', ['fixture', '--request', str(request), '--approved-sha256', hashlib.sha256(raw).hexdigest()]), patch.object(module, 'execute') as execute, contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(module.main(), 1); execute.assert_not_called()
    def test_approved_scope_is_one_four_turn_codex_run_and_rejects_other_routes(self):
        import os, uuid
        scope = ROOT / 'tests/NativeUI/codex_trial_scope.py'
        spec = importlib.util.spec_from_file_location('trial_scope', scope); specmodule = importlib.util.module_from_spec(spec); spec.loader.exec_module(specmodule)
        class LiveError(Exception): pass
        from types import SimpleNamespace
        namespace = {'os': os, 'live': SimpleNamespace(LiveError=LiveError)}; exec(specmodule.SOURCE, namespace)
        authorize = namespace['authorize_codex_trial']
        with tempfile.TemporaryDirectory() as directory:
            parent = Path(directory) / 'roundtable/team-turns'; parent.mkdir(parents=True)
            run_id = str(uuid.uuid4())
            def request(index):
                return dict(provider='codex', model=(specmodule.MODELS[0], specmodule.MODELS[1], specmodule.MODELS[1], specmodule.MODELS[0])[index], executable=specmodule.EXECUTABLE, timeout=45, prompt='Fixed instructions\n'+specmodule.QUESTION)
            for index in range(4): authorize(request(index), parent / (run_id+'-'+str(index)))
            for changes in [dict(provider='claude'), dict(model='gpt-other'), dict(executable='/usr/bin/false'), dict(timeout=60), dict(prompt='Other question')]:
                value=request(0);value.update(changes)
                with self.assertRaises(LiveError): authorize(value, parent / (run_id+'-0'))
            with self.assertRaises(LiveError): authorize(request(0), parent / (str(uuid.uuid4())+'-0'))
            with self.assertRaises(LiveError): authorize(request(0), parent / (run_id+'-4'))

    def test_mixed_live_mode_is_explicit_separate_and_keeps_cloud_scope(self):
        with tempfile.TemporaryDirectory() as directory:
            _, work = self.generate(Path(directory), '--approve-mixed-auto-team-trial', '--mixed-trial-claude', '/usr/bin/false')
            self.assertIn('func testOneExplicitlyApprovedMixedAutoTeam', (work / 'NativeScreenTests.swift').read_text())
            helper=(work / 'xcode fixture workspace/roundtable/team_turn.py').read_text()
            self.assertIn('authorize_mixed_trial(request,file.parent)', helper)
            self.assertIn('"claude", "claude-opus-5-5",', helper)
            self.assertIn('"LOCAL UI FIXTURE refuses all executables except /usr/bin/false"', (work / 'xcode fixture workspace/roundtable/live_service.py').read_text())
        for extra in [['--auto-team-fixture'], ['--approve-codex-auto-team-trial']]:
            with tempfile.TemporaryDirectory() as directory:
                with self.assertRaises(subprocess.CalledProcessError): self.generate(Path(directory), '--approve-mixed-auto-team-trial', *extra)
        with tempfile.TemporaryDirectory() as directory:
            with self.assertRaises(subprocess.CalledProcessError): self.generate(Path(directory), '--mixed-trial-claude', '/usr/bin/false')
    def test_mixed_scope_accepts_only_three_cloud_slots_in_one_run(self):
        import os, uuid
        from types import SimpleNamespace
        spec=importlib.util.spec_from_file_location('mixed_scope', ROOT / 'tests/NativeUI/mixed_trial_scope.py')
        module=importlib.util.module_from_spec(spec)
        with patch.object(sys,'path',[str(ROOT / 'tests/NativeUI'),*sys.path]):spec.loader.exec_module(module)
        class LiveError(Exception): pass
        namespace={'os':os,'live':SimpleNamespace(LiveError=LiveError)};exec(module.source('/existing/claude'),namespace)
        authorize=namespace['authorize_mixed_trial']
        with tempfile.TemporaryDirectory() as directory:
            parent=Path(directory)/'roundtable/team-turns';parent.mkdir(parents=True);run_id=str(uuid.uuid4())
            def request(index):
                return dict(provider='claude' if index==1 else 'codex',model='claude-opus-5-5' if index==1 else 'gpt-6.1-sol',executable='/existing/claude' if index==1 else module.EXECUTABLE,timeout=45,prompt=module.QUESTION)
            for index in [0,1,4]:authorize(request(index),parent/(run_id+'-'+str(index)))
            for index in [2,3,5]:
                with self.assertRaises(LiveError):authorize(request(0),parent/(run_id+'-'+str(index)))
            for changes in [dict(provider='ollama'),dict(model='claude-haiku-other'),dict(executable='/usr/bin/false'),dict(timeout=60),dict(prompt='Another question')]:
                value=request(1);value.update(changes)
                with self.assertRaises(LiveError):authorize(value,parent/(run_id+'-1'))
            with self.assertRaises(LiveError):authorize(request(0),parent/(str(uuid.uuid4())+'-0'))

if __name__ == '__main__': unittest.main()
