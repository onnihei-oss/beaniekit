"""Real disposable local-copy recovery. No original reads required and no removal interface."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import uuid

ROOT=Path(__file__).resolve().parents[1]
loader=importlib.util.spec_from_file_location('guardian_restore_tests',ROOT/'guardian/restore_plan.py')
worker=importlib.util.module_from_spec(loader);loader.loader.exec_module(worker)

class GuardianRestoreTests(unittest.TestCase):
    def setUp(self):
        temporary=tempfile.TemporaryDirectory(prefix='guardian-restore-');self.addCleanup(temporary.cleanup)
        self.base=Path(temporary.name).resolve();self.original=self.base/'Original samples';self.original.mkdir()
        self.parent=self.base/'Copy target';self.parent.mkdir();self.target=self.base/'Recovery target';self.target.mkdir()
        (self.original/'nested').mkdir();(self.original/'first.mp4').write_bytes(b'SYNTHETIC A\n'*512)
        (self.original/'nested/second.mkv').write_bytes(b'SYNTHETIC B\n'*256);(self.original/'notes.txt').write_text('Protected original')
        age=patch.object(worker.copy.scanner,'file_age_days',return_value=30);age.start();self.addCleanup(age.stop)
        plan=worker.copy.plans.build_plan(str(self.original),'captures',str(self.parent))
        copy_id=str(uuid.uuid4());spec={'version':1,'planID':str(uuid.uuid4()),'snapshotHash':'a'*64,'kind':'captures','source':str(self.original),
              'destination':str(self.parent),'rootIdentity':plan['rootIdentity'],'destinationIdentity':plan['destination']['identity'],
              'metadataDigest':plan['metadataDigest'],'files':[{k:f[k] for k in ['relativePath','bytes','identity']} for f in plan['entries'] if f['decision']=='candidate']}
        raw=json.dumps(spec,sort_keys=True,ensure_ascii=False);approved=worker.copy.approval(raw,copy_id)
        worker.copy.execute(raw,approved,copy_id,'copy');verified=worker.copy.execute(raw,approved,copy_id,'verify')
        self.source={'version':1,'copyID':copy_id,'copyApprovalHash':approved,'originalSource':str(self.original),
                     'originalRootIdentity':plan['rootIdentity'],'copyParent':str(self.parent),'copyParentIdentity':plan['destination']['identity'],'files':verified['evidence']}
        self.copy_root=self.parent/verified['folder'];self.job=str(uuid.uuid4())
        self.prepared=worker.prepare(worker.encode(self.source),str(self.target),self.job)
        self.before=self.tree(self.copy_root)
    def tree(self,path):
        return {str(p.relative_to(path)):(p.stat().st_ino,p.stat().st_mtime_ns,p.stat().st_ctime_ns,p.read_bytes()) for p in path.rglob('*') if p.is_file()}
    @property
    def restored(self):return self.target/('BeanieKit-restore-'+self.job)
    def run_phase(self,phase):return worker.execute(self.prepared['spec'],self.prepared['specHash'],self.job,phase)
    def test_real_restore_and_independent_verification_without_originals(self):
        moved=self.base/'Original now unavailable';self.original.rename(moved)
        with patch.object(worker.copy.plans,'build_plan',side_effect=AssertionError('Restore scanned originals')):
            restored=self.run_phase('restore');before=self.tree(self.restored);verified=self.run_phase('verify')
        self.assertEqual(restored['evidence'],verified['evidence']);self.assertEqual(self.tree(self.restored),before)
        self.assertEqual(self.tree(self.copy_root),self.before)
        for item in verified['evidence']:
            self.assertEqual((self.restored/item['relativePath']).read_bytes(),(moved/item['relativePath']).read_bytes())
        self.assertFalse((self.restored/'notes.txt').exists())
    def test_grace_requires_an_owned_config_with_a_positive_integer(self):
        path = self.base / 'config.json'
        self.assertIsNone(worker.configured_archive_grace(path))
        for value, expected in ((7, 7), (0, None), (True, None), ('7', None)):
            path.write_text(json.dumps({'captures': {'archive_grace_days': value}}))
            self.assertEqual(worker.configured_archive_grace(path), expected)
        path.rename(self.base / 'real-config.json')
        path.symlink_to(self.base / 'real-config.json')
        self.assertIsNone(worker.configured_archive_grace(path))

    def test_original_recovery_requires_fresh_archive_restore_and_original(self):
        path = self.original / 'first.mp4'
        args = (self.prepared['spec'], self.prepared['specHash'], self.job, path)
        with self.assertRaises((worker.copy.CopyError, FileNotFoundError)):
            worker.verify_original_recovery(*args)
        self.run_phase('restore')
        before = self.tree(self.original)
        proof = worker.verify_original_recovery(*args)
        self.assertEqual(proof['relativePath'], 'first.mp4')
        self.assertEqual(proof['restoreID'], self.job)
        self.assertEqual(self.tree(self.original), before)
        with self.assertRaises(worker.copy.CopyError):
            worker.verify_original_recovery(*args[:-1], self.original / 'notes.txt')
        result = subprocess.run(['/usr/bin/python3', '-B', str(ROOT / 'scripts/process_host.py'),
                                 'guardian/restore_plan.py', '--job', self.job,
                                 '--phase', 'verify-original', '--original', str(path),
                                 '--spec', self.prepared['spec'], '--approved-sha256',
                                 self.prepared['specHash']], capture_output=True, text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stdout or result.stderr)
        self.assertEqual(json.loads(result.stdout)['proof'], proof)
        path.write_bytes(b'changed original')
        with self.assertRaises(worker.copy.CopyError):
            worker.verify_original_recovery(*args)
        path.write_bytes(before['first.mp4'][-1])
        (self.restored / 'first.mp4').write_bytes(b'damaged restore')
        with self.assertRaises(worker.copy.CopyError):
            worker.verify_original_recovery(*args)
        (self.copy_root / 'first.mp4').rename(self.copy_root / 'missing.mp4')
        with self.assertRaises((worker.copy.CopyError, FileNotFoundError)):
            worker.verify_original_recovery(*args)

    def test_prepare_is_read_only_and_approval_covers_destination_job(self):
        self.assertEqual(list(self.target.iterdir()),[]);self.assertEqual(self.tree(self.copy_root),self.before)
        for changed_job,hash_value in [(str(uuid.uuid4()),self.prepared['specHash']),(self.job,'0'*64)]:
            with self.assertRaises(worker.copy.CopyError):worker.execute(self.prepared['spec'],hash_value,changed_job,'restore')
        self.assertEqual(list(self.target.iterdir()),[])
    def test_changed_copy_after_review_blocks_before_recovery_creation(self):
        (self.copy_root/'first.mp4').write_bytes(b'Damaged copy')
        with self.assertRaises(worker.copy.CopyError):self.run_phase('restore')
        self.assertEqual(list(self.target.iterdir()),[])
    def test_changed_receipt_after_review_blocks(self):
        receipt=self.copy_root/worker.copy.RECEIPT;value=json.loads(receipt.read_text());value['extra']='changed receipt';receipt.write_text(json.dumps(value))
        with self.assertRaises(worker.copy.CopyError):self.run_phase('restore')
        self.assertEqual(list(self.target.iterdir()),[])
    def test_missing_or_damaged_copy_cannot_prepare_review(self):
        (self.copy_root/'first.mp4').rename(self.copy_root/'renamed.mp4')
        with self.assertRaises(worker.copy.CopyError):worker.prepare(worker.encode(self.source),str(self.target),self.job)
        self.assertEqual(list(self.target.iterdir()),[])
    def test_overlapping_original_and_copy_targets_are_refused(self):
        for path in [self.original,self.original/'nested',self.parent,self.copy_root,self.base]:
            with self.assertRaises(worker.copy.CopyError):worker.prepare(worker.encode(self.source),str(path),self.job)
    def test_renamed_original_ancestor_still_protected_by_identity(self):
        moved=self.base/'Renamed originals';self.original.rename(moved)
        target=moved/'nested'
        with self.assertRaises(worker.copy.CopyError):worker.prepare(worker.encode(self.source),str(target),self.job)
        self.assertFalse(any(p.name.startswith('BeanieKit-restore-') for p in target.iterdir()))
    def test_replaced_recovery_root_and_symlink_never_redirect(self):
        old=self.base/'Previous recovery';self.target.rename(old);self.target.mkdir()
        with self.assertRaises(worker.copy.CopyError):self.run_phase('restore')
        self.target.rmdir();self.target.symlink_to(old,target_is_directory=True)
        with self.assertRaises((worker.copy.CopyError,worker.copy.scanner.GuardianError,OSError)):self.run_phase('restore')
        self.assertEqual(list(old.iterdir()),[])
    def test_existing_attempt_never_overwrites_even_without_receipt(self):
        self.restored.mkdir();(self.restored/'partial.mp4').write_bytes(b'Retain partial')
        before=self.tree(self.restored)
        with self.assertRaises(FileExistsError):self.run_phase('restore')
        with self.assertRaises((worker.copy.CopyError,OSError)):self.run_phase('verify')
        self.assertEqual(self.tree(self.restored),before)
    def test_completed_attempt_cannot_restore_twice(self):
        self.run_phase('restore');before=self.tree(self.restored)
        with self.assertRaises(FileExistsError):self.run_phase('restore')
        self.assertEqual(self.tree(self.restored),before)
    def test_corrupt_restored_bytes_never_verify_or_get_repaired(self):
        self.run_phase('restore');(self.restored/'first.mp4').write_bytes(b'DAMAGED RESTORE')
        before=self.tree(self.restored)
        with self.assertRaises(worker.copy.CopyError):self.run_phase('verify')
        self.assertEqual(self.tree(self.restored),before);self.assertEqual(self.tree(self.copy_root),self.before)
    def test_extra_restore_file_and_receipt_binding_refused(self):
        self.run_phase('restore');receipt=self.restored/worker.RECEIPT
        value=json.loads(receipt.read_text());value['specHash']='0'*64;receipt.write_text(json.dumps(value))
        with self.assertRaises(worker.copy.CopyError):self.run_phase('verify')
        (self.restored/'extra.txt').write_text('unexpected')
        before=self.tree(self.restored)
        with self.assertRaises(worker.copy.CopyError):self.run_phase('verify')
        self.assertEqual(self.tree(self.restored),before)
    def test_source_copy_change_during_restore_keeps_partial_without_receipt(self):
        real=worker.copy.copy_bytes
        def change(fd,out,size):
            real(fd,out,size)
            with (self.copy_root/'first.mp4').open('ab') as stream:stream.write(b'change')
        with patch.object(worker.copy,'copy_bytes',side_effect=change):
            with self.assertRaises(worker.copy.CopyError):self.run_phase('restore')
        self.assertTrue(self.restored.exists());self.assertFalse((self.restored/worker.RECEIPT).exists())
    def test_capacity_limit_and_remove_phase_create_nothing(self):
        from types import SimpleNamespace
        with patch.object(worker.copy.os,'fstatvfs',return_value=SimpleNamespace(f_bavail=0,f_frsize=1)):
            with self.assertRaises(worker.copy.CopyError):self.run_phase('restore')
        with self.assertRaises(worker.copy.CopyError):self.run_phase('remove')
        self.assertEqual(list(self.target.iterdir()),[])
    def test_links_in_saved_copy_never_read_or_restore(self):
        (self.copy_root/'first.mp4').rename(self.copy_root/'saved.mp4');(self.copy_root/'first.mp4').symlink_to(self.copy_root/'saved.mp4')
        with self.assertRaises((worker.copy.CopyError,OSError)):self.run_phase('restore')
        self.assertEqual(list(self.target.iterdir()),[])
    def test_isolated_cli_refuses_stale_approval(self):
        result=subprocess.run(['/usr/bin/env','python3','-I','-B',str(ROOT/'guardian/restore_plan.py'),'--job',self.job,'--phase','restore','--spec',self.prepared['spec'],'--approved-sha256','0'*64],capture_output=True,text=True)
        self.assertEqual(result.returncode,2,result.stderr);self.assertEqual(json.loads(result.stdout)['errorCode'],'staleApproval')
        self.assertEqual(list(self.target.iterdir()),[])
    def test_long_unicode_recovery_keeps_utf8_spec_receipt_and_reply_bounded(self):
        component='🧶'*60
        fd=os.open(self.original,os.O_RDONLY|os.O_DIRECTORY)
        try:
            for _ in range(3):
                os.mkdir(component,dir_fd=fd);child=os.open(component,os.O_RDONLY|os.O_DIRECTORY,dir_fd=fd);os.close(fd);fd=child
            for i in range(32):
                out=os.open(f'capture-{i}.mp4',os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600,dir_fd=fd);os.write(out,b'Synthetic Unicode recovery');os.close(out)
        finally:os.close(fd)
        plan=worker.copy.plans.build_plan(str(self.original),'captures',str(self.parent))
        copy_id=str(uuid.uuid4())
        raw=worker.encode({'version':1,'planID':str(uuid.uuid4()),'snapshotHash':'a'*64,'kind':'captures','source':str(self.original),'destination':str(self.parent),
             'rootIdentity':plan['rootIdentity'],'destinationIdentity':plan['destination']['identity'],'metadataDigest':plan['metadataDigest'],
             'files':[{k:f[k] for k in ['relativePath','bytes','identity']} for f in plan['entries'] if f['decision']=='candidate']})
        approved=worker.copy.approval(raw,copy_id);worker.copy.execute(raw,approved,copy_id,'copy');verified=worker.copy.execute(raw,approved,copy_id,'verify')
        self.source.update(copyID=copy_id,copyApprovalHash=approved,files=verified['evidence'])
        self.job=str(uuid.uuid4());self.prepared=worker.prepare(worker.encode(self.source),str(self.target),self.job)
        self.assertLess(len(self.prepared['spec'].encode()),worker.MAX_SPEC)
        self.run_phase('restore');reply=self.run_phase('verify')
        self.assertEqual(len(reply['evidence']),34)
        self.assertLess(len((self.restored/worker.RECEIPT).read_bytes()),65536)
        self.assertLess(len(worker.encode(reply).encode()),131072)

if __name__=='__main__':unittest.main()
