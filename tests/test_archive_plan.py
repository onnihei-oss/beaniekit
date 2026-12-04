"""Read-only policy/metadata checks against disposable media-shaped trees."""
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'guardian'))
import archive_plan as planner
scanner=planner.scanner

class ArchivePlanTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup)
        self.base=Path(self.temp.name).resolve();self.source=self.base/'Capture samples';self.dest=self.base/'Archive target'
        self.source.mkdir();self.dest.mkdir();self.now=time.time();self.reference=self.now+45*86400
        self.file(self.source/'old.mp4',b'old synthetic capture')
        self.file(self.source/'nested/older.mkv',b'nested synthetic capture')
        self.file(self.source/'recent.mp4',b'recent capture',recent=True)
        self.file(self.source/'recording.mp4.part',b'not finished')
        self.file(self.source/'notes.txt',b'personal original')
        self.file(self.source/'photo.jpg',b'protected photo')
        self.file(self.source/'Game/project.godot',b'project marker')
        self.file(self.source/'Game/asset.mp4',b'protected asset')
        self.file(self.source/'Photos.photoslibrary/media.mp4',b'library')
        self.file(self.source/'.hidden.mp4',b'hidden')
        outside=self.base/'outside.mp4';self.file(outside,b'outside')
        (self.source/'linked.mp4').symlink_to(outside)
        os.link(outside,self.source/'hardlinked.mp4')
        self.file(self.dest/'old.mp4',b'collision stays')
    def file(self,path,data,recent=False):
        path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(data)
        timestamp=self.reference-86400 if recent else self.now-90*86400
        os.utime(path,(timestamp,timestamp))
    def plan(self,destination=True):
        with patch.object(scanner.time,'time',return_value=self.reference):
            return planner.build_plan(str(self.source),'captures',str(self.dest) if destination else '')
    def snapshot(self):
        return {str(p.relative_to(self.base)):(p.read_bytes(),p.stat().st_ino,p.stat().st_size,p.stat().st_mtime_ns,p.stat().st_ctime_ns) for p in self.base.rglob('*') if p.is_file()}
    def test_realistic_preview_is_read_only_with_protection_reasons_and_collision(self):
        before=self.snapshot();plan=self.plan();self.assertEqual(self.snapshot(),before)
        entries={x['relativePath']:x for x in plan['entries']}
        self.assertTrue(plan['complete']);self.assertEqual(plan['candidateCount'],2)
        self.assertEqual(entries['old.mp4']['destinationState'],'collision')
        self.assertEqual(entries['nested/older.mkv']['destinationState'],'clear')
        for name in ['recent.mp4','recording.mp4.part','notes.txt','photo.jpg','Game','Photos.photoslibrary','linked.mp4','hardlinked.mp4','.hidden.mp4']:
            self.assertEqual(entries[name]['decision'],'keep',name)
        self.assertNotIn('Game/asset.mp4',entries);self.assertNotIn('Photos.photoslibrary/media.mp4',entries)
        self.assertTrue(plan['readOnly']);self.assertFalse(plan['mutationsEnabled']);self.assertEqual(plan['removalEligibleBytes'],0)
        self.assertTrue(any('conflicts' in b for b in plan['blockers']))
    def test_metadata_only_never_reads_content(self):
        with patch.object(planner.os,'read',side_effect=AssertionError('content read')),patch.object(Path,'open',side_effect=AssertionError('content open')):
            self.assertEqual(self.plan()['candidateCount'],2)
    def test_real_clock_protects_newly_created_files_despite_old_mtime(self):
        plan=planner.build_plan(str(self.source),'captures')
        self.assertEqual(plan['candidateCount'],0)
    def test_fingerprint_stable_across_time_and_changes_for_source_or_collision(self):
        first=self.plan()
        with patch.object(scanner.time,'time',return_value=self.reference+10):
            second=planner.build_plan(str(self.source),'captures',str(self.dest))
        self.assertEqual(first['metadataDigest'],second['metadataDigest'])
        (self.source/'old.mp4').write_bytes(b'changed')
        self.assertNotEqual(first['metadataDigest'],self.plan()['metadataDigest'])
        current=self.plan();self.file(self.dest/'nested/older.mkv',b'new conflict')
        self.assertNotEqual(current['metadataDigest'],self.plan()['metadataDigest'])
    def test_missing_destination_and_capacity_are_explicit_blocks(self):
        plan=self.plan(False);self.assertEqual(plan['destination']['state'],'notConfigured')
        self.assertTrue(any('No destination' in b for b in plan['blockers']))
        from types import SimpleNamespace
        with patch.object(planner.os,'fstatvfs',return_value=SimpleNamespace(f_bavail=0,f_frsize=4096)):
            self.assertTrue(any('insufficient' in b for b in self.plan()['blockers']))
    def test_destination_link_ancestor_and_existing_objects_never_followed(self):
        outside=self.base/'unselected';outside.mkdir();(self.dest/'nested').symlink_to(outside,target_is_directory=True)
        before=self.snapshot();plan=self.plan();self.assertEqual(self.snapshot(),before)
        item=next(x for x in plan['entries'] if x['relativePath']=='nested/older.mkv')
        self.assertEqual(item['destinationState'],'blockedPath');self.assertEqual(list(outside.iterdir()),[])
    def test_overlaps_symlink_roots_and_project_roots_rejected(self):
        for target in [self.source,self.source/'nested',self.base]:
            with self.assertRaises(scanner.GuardianError):planner.build_plan(str(self.source),'captures',str(target))
        redirect=self.base/'alias';redirect.symlink_to(self.source,target_is_directory=True)
        with self.assertRaises(scanner.GuardianError):planner.build_plan(str(redirect),'captures')
        with self.assertRaises(scanner.GuardianError):planner.build_plan(str(self.source/'Game'),'captures')
    def test_entry_limit_marks_incomplete_instead_of_partial_success(self):
        with patch.object(planner,'MAX_ENTRIES',3):plan=self.plan()
        self.assertFalse(plan['complete']);self.assertLessEqual(len(plan['entries']),3)
        self.assertTrue(any('limit' in x for x in plan['issues']))
    def test_downloads_protect_originals_and_do_not_recurse(self):
        source=self.base/'Downloads samples';source.mkdir()
        for name in ['installer.dmg','bundle.zip','document.pdf','photo.jpg','audio.wav','partial.zip.part','nested/deeper.zip']:
            self.file(source/name,b'fixture')
        with patch.object(scanner.time,'time',return_value=self.reference):plan=planner.build_plan(str(source),'downloads')
        candidates=[x['relativePath'] for x in plan['entries'] if x['decision']=='candidate']
        self.assertEqual(candidates,['bundle.zip','installer.dmg'])
        self.assertIn('nested',[x['relativePath'] for x in plan['entries']]);self.assertNotIn('nested/deeper.zip',[x['relativePath'] for x in plan['entries']])
    def test_replaced_root_during_scan_marks_unstable_and_stays_on_pinned_descriptor(self):
        original=scanner.iter_selected_files
        def replace(*args,**kwargs):
            self.source.rename(self.base/'original samples');self.source.mkdir();(self.source/'unselected.mp4').write_bytes(b'new tree')
            yield from original(*args,**kwargs)
        with patch.object(scanner,'iter_selected_files',side_effect=replace):plan=self.plan()
        self.assertFalse(plan['complete']);self.assertNotIn('unselected.mp4',[x['relativePath'] for x in plan['entries']])
        self.assertTrue(any('identity' in x for x in plan['issues']))
    def test_nested_filesystem_is_skipped_without_descending(self):
        original=planner.os.stat
        from types import SimpleNamespace
        def different_device(path,*args,**kwargs):
            info=original(path,*args,**kwargs)
            if path=='nested' and kwargs.get('dir_fd') is not None:
                fields={key:getattr(info,key) for key in ['st_mode','st_dev','st_ino','st_size','st_mtime_ns','st_ctime_ns','st_nlink']}
                fields['st_dev']+=1;return SimpleNamespace(**fields)
            return info
        with patch.object(planner.os,'stat',side_effect=different_device):plan=self.plan()
        self.assertFalse(plan['complete']);self.assertTrue(any('filesystem boundary' in x for x in plan['issues']))
        self.assertNotIn('nested/older.mkv',[x['relativePath'] for x in plan['entries']])
    def test_destination_nested_filesystem_blocks_collision_traversal(self):
        (self.dest/'nested').mkdir();parent=planner.directory(self.dest);opened=[]
        original_open=planner.os.open;original_stat=planner.os.fstat
        from types import SimpleNamespace
        def track(path,*args,**kwargs):
            fd=original_open(path,*args,**kwargs)
            if path=='nested':opened.append(fd)
            return fd
        def fake_stat(fd):
            info=original_stat(fd)
            return SimpleNamespace(st_dev=info.st_dev+1) if fd in opened else info
        try:
            with patch.object(planner.os,'open',side_effect=track),patch.object(planner.os,'fstat',side_effect=fake_stat):
                self.assertEqual(planner.collision(parent,'nested/older.mkv'),'blockedPath')
        finally:os.close(parent)
    def test_literal_unicode_and_shell_like_names_are_metadata_only(self):
        name="capture 'ää' $(touch never).mp4";self.file(self.source/name,b'literal name')
        plan=self.plan();self.assertIn(name,[x['relativePath'] for x in plan['entries']])
        self.assertFalse((self.source/'never').exists())
    def test_cli_contract_and_mutation_flags(self):
        command=[sys.executable,'-I','-B',str(ROOT/'guardian/beaniekit_guardian.py'),'plan-folder','--path',str(self.source),'--kind','captures']
        result=subprocess.run(command,capture_output=True,text=True);self.assertEqual(result.returncode,0,result.stderr)
        self.assertTrue(json.loads(result.stdout)['readOnly'])
        blocked=subprocess.run(command+['--apply'],capture_output=True,text=True);self.assertNotEqual(blocked.returncode,0)

if __name__=='__main__':unittest.main()
