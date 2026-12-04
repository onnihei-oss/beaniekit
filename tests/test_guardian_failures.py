"""Boundary-sized samples, real retained partial writes, deterministic faults and process death."""
import errno
import json
import os
from pathlib import Path
import selectors
import stat
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from guardian_failure_support import Samples, copy, restore, tree, sha, CHUNK, ROOT


class GuardianFailureTests(unittest.TestCase):
    def fixture(self, sizes=(131073,)):
        temporary = tempfile.TemporaryDirectory(prefix='guardian-failure-'); self.addCleanup(temporary.cleanup)
        value = Samples(temporary.name, sizes); self.addCleanup(value.close)
        return value

    def test_maximum_batch_round_trip_is_streamed_and_originals_can_be_absent_for_restore(self):
        value = self.fixture((16*1024*1024,)*4); original = tree(value.source)
        real_read, real_write = os.read, os.write; observed = {'read':0,'write':0}
        def read(fd, count): observed['read'] = max(observed['read'], count); return real_read(fd, count)
        def write(fd, data): observed['write'] = max(observed['write'], len(data)); return real_write(fd, data)
        with patch.object(os,'read',side_effect=read), patch.object(os,'write',side_effect=write):
            value.prepare_restore(); copied = tree(value.batch)
            moved = value.base/'Unavailable originals'; value.source.rename(moved)
            result = value.restore_phase('restore'); verified = value.restore_phase('verify')
        self.assertEqual(len(verified['evidence']),4); self.assertEqual(result['evidence'],verified['evidence'])
        self.assertEqual(tree(moved),original); self.assertEqual(tree(value.batch),copied)
        self.assertLessEqual(observed['read'],CHUNK); self.assertLessEqual(observed['write'],CHUNK)
        self.assertEqual(sum(i['bytes'] for i in verified['evidence']),64*1024*1024)

    def test_oversized_sparse_captures_and_batch_limits_refuse_before_content_access(self):
        for sizes in [(16*1024*1024+1,), (256*1024*1024,), (2*1024*1024*1024+1,), (16*1024*1024,)*4+(1,), (0,)*51]:
            with self.subTest(sizes=sizes):
                value = self.fixture(())
                for i,size in enumerate(sizes):
                    with (value.source/f'capture-{i}.mp4').open('xb') as stream: stream.truncate(size)
                value.freeze()
                with patch.object(copy,'file_at',side_effect=AssertionError('Oversized plan opened content')):
                    with self.assertRaises(copy.CopyError): value.copy_phase('copy')
                self.assertEqual(list(value.target.iterdir()),[])

    def test_copy_receipt_legal_short_reads_do_not_falsely_fail_verification(self):
        value = self.fixture(); value.copy_phase('copy'); before = tree(value.batch)
        inode = (value.batch/copy.RECEIPT).stat().st_ino; real = os.read
        def short(fd,count): return real(fd,min(count,7) if os.fstat(fd).st_ino==inode else count)
        with patch.object(os,'read',side_effect=short): result = value.copy_phase('verify')
        self.assertEqual(len(result['evidence']),1); self.assertEqual(tree(value.batch),before)

    def test_copy_receipt_changed_after_read_cannot_become_verified(self):
        value = self.fixture(); value.copy_phase('copy'); receipt = value.batch/copy.RECEIPT
        inode = receipt.stat().st_ino; real = os.read; changed = []
        def mutate(fd,count):
            data = real(fd,count)
            if data and os.fstat(fd).st_ino==inode and not changed:
                changed.append(True)
                with receipt.open('ab') as stream: stream.write(b' ')
            return data
        with patch.object(os,'read',side_effect=mutate):
            with self.assertRaises(copy.CopyError): value.copy_phase('verify')

    def test_short_data_reads_and_writes_complete_copy_and_restore(self):
        value = self.fixture(); before = tree(value.source); read, write = os.read, os.write
        with patch.object(os,'read',side_effect=lambda fd,n:read(fd,min(n,997))), patch.object(os,'write',side_effect=lambda fd,data:write(fd,data[:991])):
            value.prepare_restore(); value.restore_phase('restore'); result = value.restore_phase('verify')
        self.assertEqual(len(result['evidence']),1); self.assertEqual(tree(value.source),before)
        self.assertEqual(sha(value.source/'nested/capture-0.mp4'),sha(value.restored/'nested/capture-0.mp4'))

    def partial_failure(self, phase, number, zero=False):
        value = self.fixture(); originals = tree(value.source)
        if phase=='restore': value.prepare_restore()
        copied = tree(value.batch) if phase=='restore' else None
        run = value.restore_phase if phase=='restore' else value.copy_phase
        target = value.restored if phase=='restore' else value.batch
        receipt = restore.RECEIPT if phase=='restore' else copy.RECEIPT
        real = os.write; written = [0]
        def failure(fd,data):
            if written[0]>=CHUNK:
                if zero:return 0
                raise OSError(number,'Injected generated-sample write failure')
            count = real(fd,data); written[0] += count; return count
        with patch.object(os,'write',side_effect=failure):
            with self.assertRaises((OSError,copy.CopyError)):run(phase)
        self.assertEqual(written[0],CHUNK)
        self.assertEqual((target/'nested/capture-0.mp4').stat().st_size,CHUNK)
        self.assertFalse((target/receipt).exists()); retained = tree(target)
        with self.assertRaises((OSError,copy.CopyError)):run('verify')
        with self.assertRaises(FileExistsError):run(phase)
        self.assertEqual(tree(target),retained); self.assertEqual(tree(value.source),originals)
        if copied is not None:self.assertEqual(tree(value.batch),copied)

    def test_disk_full_and_quota_after_real_prefix_retain_partial_copy_and_restore(self):
        for phase in ['copy','restore']:
            for number in [errno.ENOSPC,errno.EDQUOT]:
                with self.subTest(phase=phase,errno=number):self.partial_failure(phase,number)

    def test_io_failure_after_real_prefix_retain_partial_copy_and_restore(self):
        for phase in ['copy','restore']:
            with self.subTest(phase=phase):self.partial_failure(phase,errno.EIO)

    def test_zero_write_after_real_prefix_fails_without_loop_or_repair(self):
        for phase in ['copy','restore']:
            with self.subTest(phase=phase):self.partial_failure(phase,errno.EIO,zero=True)

    def test_data_and_receipt_fsync_failures_never_automatically_mark_success(self):
        for phase in ['copy','restore']:
            for receipt_fault in [False,True]:
                with self.subTest(phase=phase,receipt=receipt_fault):
                    value = self.fixture(); originals=tree(value.source)
                    if phase=='restore':value.prepare_restore()
                    run=value.copy_phase if phase=='copy' else value.restore_phase
                    target=value.batch if phase=='copy' else value.restored
                    real=os.fsync
                    def fault(fd):
                        info=os.fstat(fd)
                        if stat.S_ISREG(info.st_mode) and ((info.st_size<CHUNK)==receipt_fault):raise OSError(errno.EIO,'Injected sample fsync failure')
                        return real(fd)
                    with patch.object(os,'fsync',side_effect=fault):
                        with self.assertRaises(OSError):run(phase)
                    retained=tree(target);self.assertEqual(tree(value.source),originals)
                    if receipt_fault:
                        self.assertEqual(len(run('verify')['evidence']),1) # Explicit content reconciliation only; no durability claim.
                    else:
                        with self.assertRaises((OSError,copy.CopyError)):run('verify')
                    self.assertEqual(tree(target),retained)

    def test_repeated_open_failures_do_not_leak_pinned_descriptors(self):
        value=self.fixture((1024,)*50); descriptor_root='/dev/fd' if sys.platform=='darwin' else '/proc/self/fd'
        before=len(os.listdir(descriptor_root)); real=os.open
        def denied(path,*args,**kwargs):
            if str(path)=='capture-25.mp4':raise OSError(errno.EMFILE,'Injected sample descriptor limit')
            return real(path,*args,**kwargs)
        for _ in range(10):
            with patch.object(os,'open',side_effect=denied):
                with self.assertRaises(OSError):value.copy_phase('copy')
        self.assertEqual(len(os.listdir(descriptor_root)),before);self.assertEqual(list(value.target.iterdir()),[])

    def test_maximum_file_count_round_trip_releases_all_descriptors(self):
        value=self.fixture((1024,)*50);descriptor_root='/dev/fd' if sys.platform=='darwin' else '/proc/self/fd'
        before=len(os.listdir(descriptor_root));original=tree(value.source)
        value.prepare_restore();value.restore_phase('restore');verified=value.restore_phase('verify')
        self.assertEqual(len(verified['evidence']),50);self.assertEqual(len(os.listdir(descriptor_root)),before)
        self.assertEqual(tree(value.source),original)

    def test_killed_workers_leave_real_partial_bytes_and_no_receipt_or_restart(self):
        for phase in ['copy','restore']:
            with self.subTest(phase=phase):
                value=self.fixture(); originals=tree(value.source)
                if phase=='restore':value.prepare_restore()
                raw=value.raw if phase=='copy' else value.review['spec']; job=value.copy_id if phase=='copy' else value.restore_id
                approved=value.approved if phase=='copy' else value.review['specHash']
                code='''import importlib.util,os,sys,time
p=sys.argv[1];s=importlib.util.spec_from_file_location('sample_worker',p);w=importlib.util.module_from_spec(s);s.loader.exec_module(w)
c=w if sys.argv[2]=='copy' else w.copy;c.scanner.file_age_days=lambda info:30
def partial(source,target,size):
 os.lseek(source,0,0);os.write(target,os.read(source,65536));os.fsync(target);print('PARTIAL READY',flush=True);time.sleep(60)
c.copy_bytes=partial
w.execute(sys.argv[3],sys.argv[4],sys.argv[5],sys.argv[2])
'''
                script=ROOT/'guardian'/('copy_plan.py' if phase=='copy' else 'restore_plan.py')
                child=subprocess.Popen([sys.executable,'-I','-B','-c',code,str(script),phase,raw,approved,job],stdout=subprocess.PIPE,stderr=subprocess.PIPE)
                try:
                    with selectors.DefaultSelector() as selector:
                        selector.register(child.stdout,selectors.EVENT_READ);self.assertTrue(selector.select(10),'Worker never reached real partial write')
                    self.assertEqual(child.stdout.readline(),b'PARTIAL READY\n')
                    child.kill();child.wait(timeout=5);self.assertLess(child.returncode,0)
                finally:
                    if child.poll() is None:child.kill();child.wait(timeout=5)
                    child.stdout.close();child.stderr.close()
                target=value.batch if phase=='copy' else value.restored;run=value.copy_phase if phase=='copy' else value.restore_phase
                receipt=copy.RECEIPT if phase=='copy' else restore.RECEIPT
                self.assertEqual((target/'nested/capture-0.mp4').stat().st_size,CHUNK);self.assertFalse((target/receipt).exists())
                retained=tree(target)
                with self.assertRaises((OSError,copy.CopyError)):run('verify')
                with self.assertRaises(FileExistsError):run(phase)
                self.assertEqual(tree(target),retained);self.assertEqual(tree(value.source),originals)

    def test_errno_classification_has_no_retry_or_removal_action(self):
        for number,expected in [(errno.ENOSPC,'diskFull'),(errno.EDQUOT,'diskFull'),(errno.EACCES,'accessDenied'),(errno.EMFILE,'resourceLimit'),(errno.EIO,'ioFailure')]:
            self.assertEqual(copy.error_code(OSError(number,'injected')),expected)

    def test_early_receipt_eof_cannot_verify_and_never_repairs(self):
        for phase in ['copy','restore']:
            with self.subTest(phase=phase):
                value=self.fixture()
                if phase=='restore':value.prepare_restore();value.restore_phase('restore')
                else:value.copy_phase('copy')
                target=value.batch if phase=='copy' else value.restored
                receipt=target/(copy.RECEIPT if phase=='copy' else restore.RECEIPT)
                inode=receipt.stat().st_ino;real=os.read;before=tree(target)
                with patch.object(os,'read',side_effect=lambda fd,n:b'' if os.fstat(fd).st_ino==inode else real(fd,n)):
                    with self.assertRaises(copy.CopyError):(value.copy_phase if phase=='copy' else value.restore_phase)('verify')
                self.assertEqual(tree(target),before)

    def test_read_io_failure_after_written_prefix_retains_both_directions(self):
        for phase in ['copy','restore']:
            with self.subTest(phase=phase):
                value=self.fixture();before=tree(value.source)
                if phase=='restore':value.prepare_restore()
                run=value.copy_phase if phase=='copy' else value.restore_phase
                read,write=os.read,os.write;written=[0]
                def fault(fd,n):
                    if written[0] and os.fstat(fd).st_size==131073:raise OSError(errno.EIO,'Injected sample read failure')
                    return read(fd,n)
                def record(fd,data):
                    count=write(fd,data);written[0]+=count;return count
                with patch.object(os,'read',side_effect=fault),patch.object(os,'write',side_effect=record):
                    with self.assertRaises(OSError):run(phase)
                target=value.batch if phase=='copy' else value.restored
                self.assertEqual((target/'nested/capture-0.mp4').stat().st_size,CHUNK)
                self.assertFalse((target/(copy.RECEIPT if phase=='copy' else restore.RECEIPT)).exists())
                self.assertEqual(tree(value.source),before)

    def test_directory_fsync_error_keeps_complete_bytes_for_explicit_check_only(self):
        for phase in ['copy','restore']:
            with self.subTest(phase=phase):
                value=self.fixture()
                if phase=='restore':value.prepare_restore()
                run=value.copy_phase if phase=='copy' else value.restore_phase
                real=os.fsync
                def fault(fd):
                    if stat.S_ISDIR(os.fstat(fd).st_mode):raise OSError(errno.EIO,'Injected sample directory sync failure')
                    return real(fd)
                with patch.object(os,'fsync',side_effect=fault):
                    with self.assertRaises(OSError):run(phase)
                target=value.batch if phase=='copy' else value.restored;before=tree(target)
                self.assertEqual(len(run('verify')['evidence']),1);self.assertEqual(tree(target),before)

    def test_capacity_headroom_boundary_is_checked_before_creating_batch(self):
        from types import SimpleNamespace
        for phase in ['copy','restore']:
            with self.subTest(phase=phase):
                value=self.fixture()
                if phase=='restore':value.prepare_restore()
                run=value.copy_phase if phase=='copy' else value.restore_phase
                threshold=(2 if phase=='copy' else 1)*131073+65536
                with patch.object(os,'fstatvfs',return_value=SimpleNamespace(f_bavail=threshold-1,f_frsize=1)):
                    with self.assertRaises(copy.CopyError) as failure:run(phase)
                    self.assertEqual(failure.exception.code,'capacity')
                target=value.target if phase=='copy' else value.recovery;self.assertEqual(list(target.iterdir()),[])
                with patch.object(os,'fstatvfs',return_value=SimpleNamespace(f_bavail=threshold,f_frsize=1)):run(phase)
                self.assertEqual(len(run('verify')['evidence']),1)


if __name__=='__main__':unittest.main()
