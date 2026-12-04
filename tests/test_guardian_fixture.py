"""Real bytes, disposable generated samples; no personal sources, services or providers."""
import contextlib
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import subprocess
import sys
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import uuid

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('guardian_fixture', ROOT/'guardian/fixture_archive.py')
lab = importlib.util.module_from_spec(spec); spec.loader.exec_module(lab)

class GuardianFixtureTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(); self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()/'workspace'; self.root.mkdir()
        (self.root/'Package.swift').write_text('fixture')
        (self.root/'guardian').mkdir(); (self.root/'guardian/fixture_archive.py').write_text('fixture')
        self.id = str(uuid.uuid4())
    def prepare(self, scenario='healthy'):
        self.scenario=scenario
        self.plan=lab.run(str(self.root),self.id,'prepare',scenario)
        self.folder=self.root/'local-data/guardian-fixtures'/self.id
        return self.plan
    def run_phase(self, phase, hash=None):
        return lab.run(str(self.root),self.id,phase,self.scenario,hash or self.plan['planHash'])
    def snapshot(self):
        return {str(p.relative_to(self.folder)):p.read_bytes() for p in self.folder.rglob('*') if p.is_file()}
    def test_healthy_copy_is_not_proof_until_verify_and_separate_restore(self):
        self.prepare(); original=self.snapshot()
        self.assertNotIn('evidence',self.run_phase('copy'))
        verified=self.run_phase('verify'); restored=self.run_phase('restore')
        self.assertEqual(verified['evidence'],restored['evidence']); self.assertEqual(len(restored['evidence']),3)
        for name,data in lab.SAMPLES.items():
            self.assertEqual((self.folder/'source'/name).read_bytes(),data)
            self.assertEqual((self.folder/'recovery'/name).read_bytes(),data)
        before=self.snapshot(); self.run_phase('reconcile'); self.assertEqual(self.snapshot(),before)
        self.assertEqual(original['plan.json'],before['plan.json'])
    def test_deliberate_corruption_stops_before_restore_and_keeps_sources(self):
        self.prepare('damaged'); self.run_phase('copy')
        for phase in ['verify','restore','reconcile']:
            with self.assertRaisesRegex(lab.LabError,'checksum mismatch'): self.run_phase(phase)
        self.assertEqual(list((self.folder/'recovery').iterdir()),[])
        for name,data in lab.SAMPLES.items(): self.assertEqual((self.folder/'source'/name).read_bytes(),data)
    def test_source_change_and_stale_plan_block_copy(self):
        self.prepare()
        with self.assertRaisesRegex(lab.LabError,'fresh review'): self.run_phase('copy','0'*64)
        (self.folder/'source/notes.fixture').write_bytes(b'changed')
        with self.assertRaisesRegex(lab.LabError,'source changed'): self.run_phase('copy')
        self.assertEqual(list((self.folder/'archive').iterdir()),[])
    def test_archive_collision_is_never_overwritten_or_automatically_retried(self):
        self.prepare(); collision=self.folder/'archive/capture-a.fixture'; collision.write_bytes(b'keep')
        with self.assertRaises(FileExistsError): self.run_phase('copy')
        self.assertEqual(collision.read_bytes(),b'keep')
        with self.assertRaises(lab.LabError): self.run_phase('reconcile')
    def test_redirected_job_or_destination_is_rejected(self):
        self.prepare(); outside=self.root/'outside'; outside.mkdir()
        archive=self.folder/'archive'; archive.rename(self.folder/'original-archive'); archive.symlink_to(outside, target_is_directory=True)
        with self.assertRaises(OSError): self.run_phase('copy')
        self.assertEqual(list(outside.iterdir()),[])
    def test_hardlinked_source_is_rejected(self):
        self.prepare(); os.link(self.folder/'source/notes.fixture',self.root/'alias')
        with self.assertRaisesRegex(lab.LabError,'Linked'): self.run_phase('copy')
    def test_replaced_destination_and_missing_recovery_do_not_create_or_repair(self):
        self.prepare(); self.run_phase('copy'); self.run_phase('verify')
        before=self.snapshot()
        with self.assertRaises(lab.LabError): self.run_phase('reconcile')
        self.assertEqual(self.snapshot(),before)
        path=self.folder/'recovery'; path.rename(self.folder/'old-recovery'); path.mkdir()
        with self.assertRaisesRegex(lab.LabError,'identity changed'): self.run_phase('restore')
        self.assertEqual(list(path.iterdir()),[])
    def test_truncated_and_unreadable_evidence_fail(self):
        self.prepare(); self.run_phase('copy'); (self.folder/'archive/capture-b.fixture').write_bytes(b'')
        with self.assertRaises(lab.LabError): self.run_phase('verify')
        with patch.object(lab,'read_at',side_effect=PermissionError('fixture')):
            with self.assertRaises(PermissionError): self.run_phase('verify')
    def test_disk_full_partial_write_is_retained_and_no_source_removed(self):
        self.prepare(); original=lab.write_at; count=0
        def fail_after_one(parent,name,data):
            nonlocal count
            count+=1
            if count==2: raise OSError('simulated disk full')
            return original(parent,name,data)
        with patch.object(lab,'write_at',side_effect=fail_after_one):
            with self.assertRaises(OSError): self.run_phase('copy')
        self.assertTrue((self.folder/'archive/capture-a.fixture').is_file())
        self.assertEqual(len(list((self.folder/'source').iterdir())),3)
        before=self.snapshot()
        with self.assertRaises(lab.LabError): self.run_phase('reconcile')
        self.assertEqual(self.snapshot(),before)
    def test_capacity_and_twenty_job_limit_fail_closed(self):
        with patch.object(lab.os,'fstatvfs',return_value=SimpleNamespace(f_bavail=0,f_frsize=4096)):
            with self.assertRaisesRegex(lab.LabError,'Not enough space'): self.prepare()
        parent=self.root/'local-data/guardian-fixtures'
        for n in range(20): (parent/str(n)).mkdir()
        with self.assertRaisesRegex(lab.LabError,'Twenty'): self.prepare()
    def test_cli_contract_reports_structured_prepare_and_phase_errors(self):
        command=[sys.executable,'-I','-B',str(ROOT/'guardian/fixture_archive.py'),'--root',str(self.root),'--job',self.id]
        prepared=subprocess.run(command+['--phase','prepare'],capture_output=True,text=True)
        self.assertEqual(prepared.returncode,0,prepared.stderr)
        payload=json.loads(prepared.stdout); self.assertTrue(payload['ok'])
        failed=subprocess.run(command+['--phase','copy','--approved-sha256','0'*64],capture_output=True,text=True)
        self.assertEqual(failed.returncode,1); self.assertEqual(json.loads(failed.stdout)['errorCode'],'staleApproval')
    def test_user_paths_and_unsupported_phases_are_not_inputs(self):
        with self.assertRaises((ValueError,lab.LabError)): lab.run(str(self.root),'../../personal','prepare')
        with self.assertRaises(lab.LabError): lab.run(str(self.root),self.id,'delete')
        self.assertFalse((self.root/'local-data').exists())

if __name__=='__main__': unittest.main()
