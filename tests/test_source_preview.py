"""Disposable compile isolation fixtures. No providers or generated app launches."""
import hashlib,importlib.util,json,os,plistlib,shutil,signal,subprocess,sys,tempfile,time,unittest,uuid
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('source_preview',ROOT/'creative/source_preview.py');preview=importlib.util.module_from_spec(spec);spec.loader.exec_module(preview)
class SourcePreviewTests(unittest.TestCase):
 def setUp(self):
  self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup);self.root=Path(self.temp.name).resolve();self.folder=self.root/'attempt café';self.folder.mkdir();self.scratch=self.root/'private-scratch';self.scratch.mkdir();(self.scratch/'tmp').mkdir()
  for name in ['home','tmp','ModuleCache','SourcePreview.app/Contents/MacOS']:(self.folder/name).mkdir(parents=True)
 def test_file_reads_reject_fifo_symbolic_hard_links_and_no_overwrite(self):
  file=self.folder/'input';preview.write(file,b'original');self.assertEqual(preview.read(file),b'original')
  with self.assertRaises(FileExistsError):preview.write(file,b'overwrite')
  with self.assertRaises(preview.PreviewError):preview.read(file,2)
  link=self.folder/'link';link.symlink_to(file)
  with self.assertRaises(OSError):preview.read(link)
  link.unlink();os.link(file,link)
  with self.assertRaises(preview.PreviewError):preview.read(file)
  fifo=self.folder/'fifo';os.mkfifo(fifo)
  with self.assertRaises(preview.PreviewError):preview.read(fifo)
  redirected=self.root/'redirected';redirected.symlink_to(self.folder,target_is_directory=True)
  with self.assertRaises(OSError):preview.directory(redirected)
 def test_request_rejects_duplicate_fields_unknown_keys_and_wrong_location(self):
  with self.assertRaises(preview.PreviewError):preview.request(b'{"version":1,"version":1}',self.folder)
  for raw in [b'[]',b'{}',b'{"version":true}',b'{"version":1,"command":"anything"}']:
   with self.assertRaises(preview.PreviewError):preview.request(raw,self.folder)
  for identity in ['../outside','a'*36,str(uuid.uuid4()).lower()]:
   with self.assertRaises((ValueError,preview.PreviewError)):preview.scratch_folder(identity)
  identity=str(uuid.uuid4()).upper();self.assertEqual(preview.scratch_folder(identity),Path('/private/tmp')/('beaniekit-source-build-'+identity))
 def test_unicode_aliases_are_same_inode_only_and_profiles_are_deny_default(self):
  expected=self.folder.stat()
  for form in preview.folder_forms(self.folder):self.assertEqual((form.stat().st_dev,form.stat().st_ino),(expected.st_dev,expected.st_ino))
  for profile in [preview.compiler_profile(self.folder,self.scratch),preview.signer_profile(self.folder,self.scratch)]:
   text=profile.decode();self.assertIn('(deny default)',text);self.assertNotIn('(allow default)',text);self.assertNotIn('(allow network',text);self.assertNotIn('(subpath "/private/tmp")',text);self.assertNotIn('(subpath "/Users")',text)
  compiler=preview.compiler_profile(self.folder,self.scratch).decode();self.assertIn('swift-frontend',compiler);self.assertNotIn('(subpath '+preview.quote(preview.TOOLCHAIN)+')',compiler)
 def env(self):return dict(PATH='/usr/bin:/bin',HOME=str(self.folder/'home'),TMPDIR=str(self.scratch/'tmp')+'/',DEVELOPER_DIR=str(preview.DEVELOPER))
 def sandbox(self,kind,args,**kwargs):
  file=self.folder/(kind+'.sb');file.write_bytes((preview.compiler_profile if kind=='compile' else preview.signer_profile)(self.folder,self.scratch))
  return subprocess.run(['/usr/bin/sandbox-exec','-f',str(file)]+list(map(str,args)),cwd=self.folder,env=self.env(),capture_output=True,timeout=20,**kwargs)
 def test_actual_compiler_sandbox_denies_outside_include_output_and_child_exec(self):
  outside=self.root/'outside.h';outside.write_text('ORIGINAL_OUTSIDE_SENTINEL\n');sha=hashlib.sha256(outside.read_bytes()).hexdigest()
  source=self.folder/'Input.c';source.write_text('#include "'+str(outside)+'"\nint fixture(void){return 1;}\n')
  failed=self.sandbox('compile',[preview.TOOLCHAIN/'clang','-E',source]);self.assertNotEqual(failed.returncode,0);self.assertIn(b'Operation not permitted',failed.stderr);self.assertNotIn(b'ORIGINAL_OUTSIDE_SENTINEL',failed.stdout)
  source.write_text('int fixture(void){return 1;}\n');output=self.root/'outside.o';failed=self.sandbox('compile',[preview.TOOLCHAIN/'clang','-c',source,'-o',output]);self.assertNotEqual(failed.returncode,0);self.assertFalse(output.exists())
  blocked=self.sandbox('compile',['/usr/bin/touch',str(self.folder/'home/child-created')]);self.assertNotEqual(blocked.returncode,0);self.assertFalse((self.folder/'home/child-created').exists());self.assertEqual(hashlib.sha256(outside.read_bytes()).hexdigest(),sha)
 def test_actual_signer_cannot_follow_bundle_binary_to_outside_fixture(self):
  outside=self.root/'outside-binary';shutil.copyfile('/usr/bin/true',outside);before=outside.read_bytes()
  app=self.folder/'SourcePreview.app';(app/'Contents/MacOS/SourcePreview').symlink_to(outside)
  (app/'Contents/Info.plist').write_bytes(plistlib.dumps(dict(CFBundleExecutable='SourcePreview',CFBundleIdentifier='local.beaniekit.negative-signature',CFBundlePackageType='APPL')))
  entitlement=self.folder/'preview.entitlements';entitlement.write_bytes(plistlib.dumps(preview.ENTITLEMENTS))
  result=self.sandbox('sign',['/usr/bin/codesign','--force','--sign','-','--timestamp=none','--options','runtime','--entitlements',entitlement,app]);self.assertEqual(outside.read_bytes(),before)
  # codesign may replace a bundle symlink rather than following it. The direct
  # outside-target negative control must be denied, and the sentinel unchanged.
  direct=self.sandbox('sign',['/usr/bin/codesign','--force','--sign','-','--timestamp=none',outside]);self.assertNotEqual(direct.returncode,0);self.assertEqual(outside.read_bytes(),before)
 def supervise_fixture(self,mode):
  script=self.root/'supervisor.py';script.write_text('''import importlib.util,os,selectors,sys,time,json
from pathlib import Path
module,folder,mode=sys.argv[1:];folder=Path(folder)
spec=importlib.util.spec_from_file_location('preview',module);p=importlib.util.module_from_spec(spec);spec.loader.exec_module(p)
child=folder/'child.pid'
code='import os,time;open('+repr(str(child))+',"w").write(str(os.getpid()));time.sleep(30)'
if mode=='output':code='import os;os.write(1,b"x"*1000000)'
if mode=='descendant':code='import subprocess,sys;subprocess.Popen([sys.executable,"-c",'+repr(code)+'])'
if mode=='close':
 code='import subprocess,sys,time;subprocess.Popen([sys.executable,"-c",'+repr(code)+'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL);time.sleep(.1)'
 original=p.selectors.DefaultSelector
 class BrokenClose(original):
  def close(self):super().close();raise RuntimeError('controlled close failure')
 p.selectors.DefaultSelector=BrokenClose
if mode=='selector':
 def broken():
  end=time.monotonic()+2
  while not child.exists() and time.monotonic()<end:time.sleep(.01)
  raise RuntimeError('controlled selector setup failure')
 p.selectors.DefaultSelector=broken
if mode=='resource':p.process_group_bytes=lambda:(1073741825,[os.getpid(),*([int(child.read_text())] if child.exists() else [])])
if mode=='accounting':
 def broken():raise RuntimeError('controlled accounting failure')
 p.process_group_bytes=broken
try:
 result=p.supervise([sys.executable,'-c',code],folder,dict(PATH='/usr/bin:/bin'),time.monotonic()+.35,time.monotonic,limit=64)
 result['output']=result['output'].decode(errors='replace');print(json.dumps(result),flush=True)
except RuntimeError:print('SETUP_FAILED_CLEANLY',flush=True)
''')
  p=subprocess.run([sys.executable,'-B',str(script),str(ROOT/'creative/source_preview.py'),str(self.folder),mode],capture_output=True,start_new_session=True,timeout=8)
  pidfile=self.folder/'child.pid'
  if pidfile.exists():
   pid=int(pidfile.read_text());end=time.monotonic()+3
   while time.monotonic()<end:
    try:os.kill(pid,0)
    except ProcessLookupError:break
    time.sleep(.02)
   else:self.fail('Own disposable child survived supervision')
  return p
 def test_supervisor_setup_failure_cleans_child(self):
  p=self.supervise_fixture('selector');self.assertEqual(p.returncode,0,p.stderr);self.assertIn(b'SETUP_FAILED_CLEANLY',p.stdout)
 def test_supervisor_close_failure_still_cleans_detached_pipe_descendant(self):
  p=self.supervise_fixture('close');self.assertEqual(p.returncode,0,p.stderr);self.assertIn(b'SETUP_FAILED_CLEANLY',p.stdout)
 def test_supervisor_timeout_cleans_child(self):
  p=self.supervise_fixture('timeout');self.assertEqual(p.returncode,0,p.stderr);self.assertEqual(json.loads(p.stdout)['state'],'timedOut')
 def test_supervisor_output_is_bounded_and_cleanup_finishes(self):
  p=self.supervise_fixture('output');self.assertEqual(p.returncode,0,p.stderr);result=json.loads(p.stdout);self.assertEqual(result['state'],'outputLimit');self.assertLessEqual(len(result['output']),64)
 def test_supervisor_parent_early_exit_cleans_inherited_pipe_descendant(self):
  p=self.supervise_fixture('descendant');self.assertEqual(p.returncode,0,p.stderr);self.assertEqual(json.loads(p.stdout)['state'],'timedOut')
 def test_supervisor_sampled_resource_limit_stops_without_allocating_memory(self):
  p=self.supervise_fixture('resource');self.assertEqual(p.returncode,0,p.stderr);self.assertEqual(json.loads(p.stdout)['state'],'resourceLimit')
 def test_supervisor_accounting_failure_kills_own_private_group_fail_closed(self):
  p=self.supervise_fixture('accounting');self.assertEqual(p.returncode,-signal.SIGKILL);self.assertFalse((self.folder/'build-receipt.json').exists())
if __name__=='__main__':unittest.main()
