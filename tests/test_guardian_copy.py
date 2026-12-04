"""Disposable source/destination byte tests; no models, personal files or removal entry point."""
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import uuid

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location('copy_worker_tests', ROOT/'guardian/copy_plan.py')
worker = importlib.util.module_from_spec(SPEC); SPEC.loader.exec_module(worker)

class GuardianCopyTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='guardian-copy-')
        self.base = Path(self.temporary.name).resolve()
        self.source = self.base/'Capture samples'; self.source.mkdir()
        self.target = self.base/'Copy target'; self.target.mkdir()
        (self.source/'nested').mkdir()
        (self.source/'first.mp4').write_bytes(b'SYNTHETIC CAPTURE A\n'*2048)
        (self.source/'nested/second.mkv').write_bytes(b'SYNTHETIC CAPTURE B\n'*512)
        (self.source/'notes.txt').write_text('Protected original')
        self.age = patch.object(worker.scanner, 'file_age_days', return_value=30)
        self.age.start(); self.addCleanup(self.age.stop); self.addCleanup(self.temporary.cleanup)
        plan = worker.plans.build_plan(str(self.source),'captures',str(self.target))
        self.value = {'version':1,'planID':str(uuid.uuid4()),'snapshotHash':'a'*64,'kind':'captures',
                      'source':plan['source'],'destination':plan['destination']['path'],'rootIdentity':plan['rootIdentity'],
                      'destinationIdentity':plan['destination']['identity'],'metadataDigest':plan['metadataDigest'],
                      'files':[{k:f[k] for k in ['relativePath','bytes','identity']} for f in plan['entries'] if f['decision']=='candidate']}
        self.job = str(uuid.uuid4())
        self.before = self.tree(self.source)
    def tree(self, root):
        return {str(p.relative_to(root)): (p.stat().st_ino,p.stat().st_mtime_ns,p.stat().st_ctime_ns,p.read_bytes()) for p in root.rglob('*') if p.is_file()}
    def run_phase(self, phase, value=None, approved=None):
        raw=json.dumps(value or self.value,sort_keys=True,separators=(',',':'))
        return worker.execute(raw,approved or worker.approval(raw,self.job),self.job,phase)
    @property
    def batch(self):return self.target/('BeanieKit-copy-'+self.job)
    def test_copy_is_unverified_then_independent_read_only_verification(self):
        reply=self.run_phase('copy'); self.assertEqual(len(reply['evidence']),2)
        self.assertEqual(self.tree(self.source),self.before)
        self.assertFalse((self.batch/'notes.txt').exists())
        copied=self.tree(self.batch); verified=self.run_phase('verify')
        self.assertEqual(reply['evidence'],verified['evidence']); self.assertEqual(self.tree(self.batch),copied)
        for item in verified['evidence']:
            self.assertEqual(item['sha256'],hashlib.sha256((self.source/item['relativePath']).read_bytes()).hexdigest())
    def test_approval_hash_and_unknown_phases_cannot_write(self):
        with self.assertRaises(worker.CopyError):self.run_phase('copy',approved='0'*64)
        with self.assertRaises(worker.CopyError):self.run_phase('remove')
        self.assertEqual(list(self.target.iterdir()),[])
    def test_changed_source_stops_before_any_destination_write(self):
        (self.source/'first.mp4').write_bytes(b'Changed synthetic bytes')
        with self.assertRaises(worker.CopyError):self.run_phase('copy')
        self.assertEqual(list(self.target.iterdir()),[])
    def test_destination_relative_collision_stops_before_batch(self):
        (self.target/'first.mp4').write_bytes(b'Never overwrite')
        with self.assertRaises(worker.CopyError):self.run_phase('copy')
        self.assertEqual((self.target/'first.mp4').read_bytes(),b'Never overwrite');self.assertFalse(self.batch.exists())
    def test_existing_attempt_is_consumed_even_without_receipt(self):
        self.batch.mkdir();(self.batch/'partial.mp4').write_bytes(b'Retain partial')
        before=self.tree(self.batch)
        with self.assertRaises(FileExistsError):self.run_phase('copy')
        self.assertEqual(self.tree(self.batch),before)
    def test_complete_attempt_cannot_copy_twice(self):
        self.run_phase('copy');before=self.tree(self.batch)
        with self.assertRaises(FileExistsError):self.run_phase('copy')
        self.assertEqual(self.tree(self.batch),before)
    def test_damaged_copy_cannot_verify_and_is_never_repaired(self):
        self.run_phase('copy');(self.batch/'first.mp4').write_bytes(b'DAMAGED')
        before=self.tree(self.batch)
        with self.assertRaises(worker.CopyError):self.run_phase('verify')
        self.assertEqual(self.tree(self.batch),before);self.assertEqual(self.tree(self.source),self.before)
    def test_missing_receipt_and_extra_file_cannot_become_success(self):
        self.run_phase('copy');(self.batch/'unexpected.txt').write_text('unexpected')
        before=self.tree(self.batch)
        with self.assertRaises(worker.CopyError):self.run_phase('verify')
        self.assertEqual(self.tree(self.batch),before)
        # A different attempt with only partial bytes has no receipt and cannot be repaired by verify.
        self.job=str(uuid.uuid4());self.batch.mkdir();(self.batch/'first.mp4').write_bytes(b'partial')
        with self.assertRaises(worker.CopyError):self.run_phase('verify')
        self.assertEqual(sorted(p.name for p in self.batch.iterdir()),['first.mp4'])
    def test_source_changes_during_copy_leave_partial_unverified(self):
        real=worker.copy_bytes
        def changed(source,target,size):
            real(source,target,size)
            with (self.source/'first.mp4').open('ab') as stream:stream.write(b'changed')
        with patch.object(worker,'copy_bytes',side_effect=changed):
            with self.assertRaises(worker.CopyError):self.run_phase('copy')
        self.assertTrue(self.batch.exists());self.assertFalse((self.batch/worker.RECEIPT).exists())
        with self.assertRaises((worker.CopyError,OSError)):self.run_phase('verify')
    def test_source_and_destination_links_never_redirect_copy(self):
        saved=self.base/'saved';self.source.rename(saved);self.source.symlink_to(saved,target_is_directory=True)
        with self.assertRaises((worker.CopyError,worker.scanner.GuardianError,OSError)):self.run_phase('copy')
        self.assertEqual(list(self.target.iterdir()),[])
    def test_limits_and_path_traversal_rejected_before_io(self):
        for path in ['../outside.mp4','/outside.mp4','nested/../outside.mp4']:
            bad=json.loads(json.dumps(self.value));bad['files'][0]['relativePath']=path
            with self.assertRaises(worker.CopyError):self.run_phase('copy',bad)
        bad=json.loads(json.dumps(self.value));bad['files'][0]['bytes']=worker.MAX_FILE_BYTES+1
        with self.assertRaises(worker.CopyError):self.run_phase('copy',bad)
        self.assertEqual(list(self.target.iterdir()),[])
    def test_capacity_failure_leaves_no_batch(self):
        from types import SimpleNamespace
        with patch.object(worker.os,'fstatvfs',return_value=SimpleNamespace(f_bavail=1,f_frsize=1)):
            with self.assertRaises(worker.CopyError):self.run_phase('copy')
        self.assertEqual(list(self.target.iterdir()),[])
    def test_receipt_is_bound_to_job_and_destination_identity(self):
        self.run_phase('copy');receipt=self.batch/worker.RECEIPT
        value=json.loads(receipt.read_text());value['specHash']='0'*64;receipt.write_text(json.dumps(value))
        before=self.tree(self.batch)
        with self.assertRaises(worker.CopyError):self.run_phase('verify')
        self.assertEqual(self.tree(self.batch),before)
    def test_isolated_cli_rejects_unapproved_spec_without_writes(self):
        raw=json.dumps(self.value)
        result=subprocess.run(['/usr/bin/env','python3','-I','-B',str(ROOT/'guardian/copy_plan.py'),'--job',self.job,'--phase','copy','--spec',raw,'--approved-sha256','0'*64],capture_output=True,text=True)
        self.assertEqual(result.returncode,2,result.stderr);self.assertEqual(json.loads(result.stdout)['errorCode'],'staleApproval')
        self.assertEqual(list(self.target.iterdir()),[])
    def test_long_unicode_paths_fit_receipt_and_reply_without_ascii_expansion(self):
        component='🧶'*60  # 240 UTF-8 bytes, below the per-component filesystem limit.
        fd=os.open(self.source,os.O_RDONLY|os.O_DIRECTORY)
        try:
            for _ in range(3):
                os.mkdir(component,dir_fd=fd)
                child=os.open(component,os.O_RDONLY|os.O_DIRECTORY,dir_fd=fd);os.close(fd);fd=child
            for i in range(32):
                output=os.open(f'capture-{i}.mp4',os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600,dir_fd=fd)
                os.write(output,b'Synthetic Unicode capture');os.close(output)
        finally:os.close(fd)
        observed=worker.plans.build_plan(str(self.source),'captures',str(self.target))
        self.value['metadataDigest']=observed['metadataDigest']
        self.value['files']=[{k:f[k] for k in ['relativePath','bytes','identity']} for f in observed['entries'] if f['decision']=='candidate']
        raw=json.dumps(self.value,ensure_ascii=False,separators=(',',':'))
        self.assertLess(len(raw.encode()),worker.MAX_SPEC)
        approved=worker.approval(raw,self.job)
        copied=worker.execute(raw,approved,self.job,'copy')
        verified=worker.execute(raw,approved,self.job,'verify')
        self.assertEqual(copied['evidence'],verified['evidence'])
        self.assertLess(len(json.dumps(verified,ensure_ascii=False).encode()),65536)
    def test_evidence_walk_rechecks_opened_directory_device_and_identity(self):
        self.run_phase('copy')
        real=worker.owned_directory
        def replaced(fd):
            value=real(fd)
            return [value[0]+1,value[1]]
        # Simulate a foreign mount opened between lstat and directory-open during the evidence walk.
        fd=os.open(self.batch,os.O_RDONLY|os.O_DIRECTORY)
        try:
            with patch.object(worker,'owned_directory',side_effect=replaced):
                with self.assertRaises(worker.CopyError):worker.exact_tree(fd,self.value['files'])
        finally:os.close(fd)
    def test_changing_batch_id_invalidates_the_same_approval(self):
        raw=json.dumps(self.value,sort_keys=True,separators=(',',':'))
        approved=worker.approval(raw,self.job)
        with self.assertRaises(worker.CopyError):worker.execute(raw,approved,str(uuid.uuid4()),'copy')
        self.assertEqual(list(self.target.iterdir()),[])

if __name__=='__main__':unittest.main()
