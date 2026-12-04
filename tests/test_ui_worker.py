"""Disposable UI implementation artifacts only. No model, GUI or real compiler calls."""
import hashlib,importlib.util,json,os,plistlib,shutil,subprocess,sys,tempfile,unittest,uuid
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('ui_worker',ROOT/'creative/ui_worker.py');worker=importlib.util.module_from_spec(spec);spec.loader.exec_module(worker)
STYLE={'version':1,'headline':'Make room for good ideas.','subtitle':'A calm native workshop with Butler close by.','layout':'split','density':'compact','accent':'teal','butlerSize':72}
class UIWorkerTests(unittest.TestCase):
 def setUp(self):
  self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup);self.root=Path(self.temp.name).resolve()/'Workspace café';self.root.mkdir()
  for name in worker.ATTACHED_SOURCES:
   target=self.root/name;target.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(ROOT/name,target)
  self.ident=str(uuid.uuid4()).upper();self.folder=self.root/'local-data/ui-worker'/self.ident;self.folder.mkdir(parents=True)
  self.request={'id':self.ident,'style':dict(STYLE),'sources':worker.source_hashes(self.root,{'sources':dict.fromkeys(worker.ATTACHED_SOURCES,'')}),'state':'generating','brief':'UI + Butler test'}
 def stage(self):
  result=worker.stage(self.root,self.folder,self.request);self.request['manifestHash']=worker.digest((self.folder/'manifest.json').read_bytes());return result
 def fake_compile(self,args,folder,env):
  self.assertEqual(args[0:2],['/usr/bin/xcrun','swiftc']);self.assertIn('-D',args);self.assertIn('UI_WORKER_STANDALONE',args)
  self.assertEqual(set(Path(x).name for x in args if x.endswith('.swift')),{'UIWorkerStyle.swift','UIWorkerDesign.swift','UIWorkerCandidateSurface.swift','PreviewMain.swift'} | ({'ButlerSpritePortrait.swift'} if 'UI_WORKER_ANIMATED' in args else set()) | ({'ButlerArmRig.swift'} if 'UI_WORKER_ART_V4' in args else set()) | ({'ButlerContactRig.swift'} if 'UI_WORKER_ART_V5' in args else set()) | ({'ButlerAttachedRig.swift'} if 'UI_WORKER_ART_V6' in args else set()))
  self.assertEqual(env['HOME'],str(folder/'home'));self.assertNotIn('API_KEY',env);self.assertEqual(env['DEVELOPER_DIR'],'/Applications/Xcode.app/Contents/Developer')
  Path(args[-1]).write_bytes(b'FAKE COMPILER OUTPUT, NOT A NATIVE APP')
  return {'state':'succeeded','exitCode':0,'stdout':'','stderr':''}
 def test_stage_produces_one_file_patch_literal_source_and_no_working_change(self):
  before=worker.source_hashes(self.root);manifest=self.stage()
  self.assertEqual(worker.source_hashes(self.root),before)
  self.assertEqual(manifest['ownerReview'],'pending');self.assertEqual(set(manifest['files']),set(worker.ATTACHED_STAGED)|{'UIWorkerDesign.swift','change.patch'})
  patch=(self.folder/'change.patch').read_text();self.assertIn('--- a/macOS/BeanieKit/UIWorkerDesign.swift',patch);self.assertNotIn('Guardian',patch)
  apply=self.root/'patch-check';(apply/'macOS/BeanieKit').mkdir(parents=True);shutil.copyfile(self.folder/'base.swift',apply/'macOS/BeanieKit/UIWorkerDesign.swift')
  result=subprocess.run(['/usr/bin/git','apply','--check',str(self.folder/'change.patch')],cwd=apply,capture_output=True)
  self.assertEqual(result.returncode,0,result.stderr)
  for name,digest in manifest['files'].items():self.assertEqual(worker.digest(worker.read(self.folder/name,4_194_304)),digest)
 def test_strict_profile_refuses_unknown_fields_code_choices_and_oversize(self):
  for key,value in [('command','touch bad'),('version',True),('layout','../other'),('density','tiny'),('accent','https://x'),('butlerSize',4096),('headline','é'*49),('subtitle','Hi\nthere')]:
   profile=dict(STYLE);profile[key]=value
   with self.assertRaises(worker.WorkerError):worker.style(profile)
 def test_unicode_literals_do_not_create_swift_interpolation_or_code(self):
  profile=dict(STYLE);profile['headline']='\\(fatalError("injected"))';profile['subtitle']='Quotes " and backslash \\ with café'
  source=worker.source(profile).decode()
  self.assertEqual(worker.literal(profile['headline']),r'"\\(fatalError(\"injected\"))"');self.assertIn(worker.literal(profile['headline']),source);self.assertIn('\\u{e9}',source)
 def test_staging_never_overwrites_and_refuses_changed_base_or_symlink(self):
  self.stage();before=(self.folder/'change.patch').read_bytes()
  with self.assertRaises(FileExistsError):worker.stage(self.root,self.folder,self.request)
  self.assertEqual((self.folder/'change.patch').read_bytes(),before)
  base=self.root/worker.SOURCES[1];base.write_text('changed')
  with self.assertRaises(worker.WorkerError):worker.build(self.root,self.folder,self.request,runner=self.fake_compile)
  self.assertFalse((self.folder/'UIWorkerPreview.app').exists())
 def test_tampering_fixed_source_or_diff_even_with_forged_manifest_is_refused(self):
  for target in ['UIWorkerDesign.swift','UIWorkerCandidateSurface.swift','change.patch']:
   with self.subTest(target=target):
    folder=self.folder/target.replace('.','-');folder.mkdir();manifest=worker.stage(self.root,folder,self.request)
    (folder/target).write_text('import Foundation\nlet evil = Process()\n')
    manifest['files'][target]=worker.digest((folder/target).read_bytes());(folder/'manifest.json').write_bytes(worker.encoded(manifest));request={**self.request,'manifestHash':worker.digest((folder/'manifest.json').read_bytes())}
    with self.assertRaises(worker.WorkerError):worker.check(folder,request)
 def test_fifo_symlink_and_hardlink_are_rejected_without_blocking(self):
  source=self.folder/'fifo';os.mkfifo(source)
  with self.assertRaises(worker.WorkerError):worker.read(source)
  source.unlink();source.symlink_to(self.root/worker.SOURCES[0])
  with self.assertRaises(worker.WorkerError):worker.read(source)
  source.unlink();os.link(self.root/worker.SOURCES[0],source)
  with self.assertRaises(worker.WorkerError):worker.read(source)
 def test_build_uses_only_fixed_sources_private_cache_and_independent_receipt(self):
  self.stage();receipt=worker.build(self.root,self.folder,self.request,runner=self.fake_compile)
  self.assertFalse(receipt['installed']);self.assertEqual(receipt['ownerReview'],'pending');self.assertEqual(receipt['version'],6);self.assertEqual(len(receipt['files']),7)
  info=plistlib.loads((self.folder/'UIWorkerPreview.app/Contents/Info.plist').read_bytes());self.assertEqual(info['CFBundleIdentifier'],'local.beaniekit.ui-worker-preview')
  for name,digest in receipt['files'].items():self.assertEqual(worker.digest(worker.read(self.folder/name,16_777_216)),digest)
  with self.assertRaises(FileExistsError):worker.build(self.root,self.folder,self.request,runner=self.fake_compile)
 def test_compiler_failure_retains_partials_without_success_receipt(self):
  self.stage()
  def fail(args,folder,env):Path(args[-1]).write_bytes(b'PARTIAL');return {'state':'timedOut','exitCode':-15,'stdout':'partial compiler output','stderr':''}
  with self.assertRaises(worker.WorkerError):worker.build(self.root,self.folder,self.request,runner=fail)
  self.assertEqual((self.folder/'UIWorkerPreview.app/Contents/MacOS/UIWorkerPreview').read_bytes(),b'PARTIAL')
  self.assertFalse((self.folder/'build-receipt.json').exists())
 def test_late_valid_compiler_exit_keeps_binary_without_success_receipt(self):
  self.stage()
  def late(args,folder,env):
   self.fake_compile(args,folder,env)
   return {'state':'succeeded','exitCode':0,'stdout':'','stderr':'','deadlineExceeded':True}
  with self.assertRaises(worker.WorkerError):worker.build(self.root,self.folder,self.request,runner=late)
  self.assertTrue((self.folder/'UIWorkerPreview.app/Contents/MacOS/UIWorkerPreview').exists())
  self.assertFalse((self.folder/'build-receipt.json').exists())
 def test_noisy_compiler_capture_is_bounded_and_terminated(self):
  result=worker.bounded_compiler([sys.executable,'-c','import os; os.write(1,b"x"*1000000)'],self.folder,{'PATH':'/usr/bin:/bin'})
  self.assertEqual(result['state'],'outputLimit');self.assertLessEqual(len(result['stdout'].encode()),8192);self.assertLessEqual(len(result['stderr'].encode()),16384)
 def test_cli_one_use_claim_and_wrong_request_location(self):
  path=self.folder/'stage-request.json';path.write_bytes(worker.encoded(self.request));sha=worker.digest(path.read_bytes())
  command=[sys.executable,str(self.root/'creative/ui_worker.py'),'stage','--request',str(path),'--approved-sha256',sha]
  env={**os.environ,'PYTHONDONTWRITEBYTECODE':'1'}
  first=subprocess.run(command,capture_output=True,env=env,start_new_session=True);self.assertEqual(first.returncode,0,first.stdout+first.stderr)
  second=subprocess.run(command,capture_output=True,env=env,start_new_session=True);self.assertNotEqual(second.returncode,0)
  self.assertEqual((self.folder/'stage-consumed').read_text(),sha)

 def test_legacy_contract_still_stages_and_builds_exactly_four_sources_and_original_art(self):
  folder=self.folder/'legacy';folder.mkdir()
  selected={'sources':{name:'' for name in worker.LEGACY_SOURCES}}
  request={**self.request,'sources':worker.source_hashes(self.root,selected)}
  manifest=worker.stage(self.root,folder,request);request['manifestHash']=worker.digest((folder/'manifest.json').read_bytes())
  self.assertEqual(manifest['version'],1);self.assertEqual(set(manifest['files']),set(worker.LEGACY_STAGED)|{'UIWorkerDesign.swift','change.patch'})
  receipt=worker.build(self.root,folder,request,runner=self.fake_compile)
  self.assertEqual(receipt['version'],1);self.assertEqual(len(receipt['files']),3)
  self.assertFalse((folder/'ButlerSpritePortrait.swift').exists())
  self.assertFalse((folder/'UIWorkerPreview.app/Contents/Resources/ButlerGreeting-v3.png').exists())
 def test_partial_hybrid_and_unknown_contracts_fail_before_writing_or_compiling(self):
  for sources in [None,[],{**self.request['sources'],'../../private':'a'*64},{k:v for k,v in self.request['sources'].items() if k!='macOS/BeanieKit/Resources/ButlerGreeting-v3.png'}]:
   with self.assertRaises(worker.WorkerError):worker.stage(self.root,self.folder,{**self.request,'sources':sources})
   self.assertEqual(list(self.folder.iterdir()),[])
  self.stage();manifest=json.loads((self.folder/'manifest.json').read_bytes());manifest['version']=True
  (self.folder/'manifest.json').write_bytes(worker.encoded(manifest));request={**self.request,'manifestHash':worker.digest((self.folder/'manifest.json').read_bytes())}
  with self.assertRaises(worker.WorkerError):worker.check(self.folder,request)
 def test_new_art_is_frozen_and_change_during_compile_retains_partial_without_receipt(self):
  manifest=self.stage();self.assertEqual(manifest['version'],6)
  self.assertIn('ButlerSpritePortrait.swift',manifest['files'])
  for name in worker.ANIMATION_ASSETS:self.assertIn(name,manifest['files'])
  def changed(args,folder,env):
   self.assertIn('UI_WORKER_ANIMATED',args);self.fake_compile(args,folder,env)
   (self.root/'macOS/BeanieKit/Resources/ButlerGreeting-v4.png').write_bytes(b'changed after exact review')
   return {'state':'succeeded','exitCode':0,'stdout':'','stderr':''}
  with self.assertRaises(worker.WorkerError):worker.build(self.root,self.folder,self.request,runner=changed)
  self.assertTrue((self.folder/'UIWorkerPreview.app/Contents/MacOS/UIWorkerPreview').is_file())
  self.assertFalse((self.folder/'build-receipt.json').exists())

 def test_version_two_animation_keeps_exact_historical_assets_and_compiler_mode(self):
  sources={k:v for k,v in self.request['sources'].items() if k in worker.LEGACY_ANIMATED_SOURCES}
  folder=self.folder/'version-two';folder.mkdir();request={**self.request,'sources':sources}
  manifest=worker.stage(self.root,folder,request);request['manifestHash']=worker.digest((folder/'manifest.json').read_bytes())
  self.assertEqual(manifest['version'],2)
  self.assertNotIn('ButlerGreeting-v4.png',manifest['files'])
  def old_compile(args,path,env):
   self.assertIn('UI_WORKER_ANIMATED',args);self.assertNotIn('UI_WORKER_ART_V3',args)
   return self.fake_compile(args,path,env)
  receipt=worker.build(self.root,folder,request,runner=old_compile)
  self.assertEqual(receipt['version'],2);self.assertEqual(len(receipt['files']),6)
  self.assertFalse((folder/'UIWorkerPreview.app/Contents/Resources/ButlerGreeting-v4.png').exists())
  self.assertNotIn('UIWorkerPreview.app/Contents/Resources/ButlerGreeting-v4.png',receipt['files'])

 def owner_request(self):
  return {k:self.request[k] for k in ['id','sources','style']} | {'ownerVariant':{'id':str(uuid.uuid4()).upper(),'sha256':'c'*64}}
 def test_owner_origin_is_frozen_in_patch_and_receipt_with_unique_app_identity(self):
  request=self.owner_request();manifest=worker.stage(self.root,self.folder,request)
  request['manifestHash']=worker.digest((self.folder/'manifest.json').read_bytes())
  self.assertEqual(manifest['ownerVariant'],request['ownerVariant'])
  receipt=worker.build(self.root,self.folder,request,runner=self.fake_compile)
  self.assertEqual(receipt['ownerVariant'],request['ownerVariant'])
  info=plistlib.loads((self.folder/'UIWorkerPreview.app/Contents/Info.plist').read_bytes())
  self.assertEqual(info['CFBundleIdentifier'],'local.beaniekit.owner-preview.'+self.ident.lower())
  self.assertNotIn('model',manifest);self.assertNotIn('tokens',receipt)
 def test_owner_requests_refuse_invented_model_usage_and_bad_origin_before_writes(self):
  for key,value in [('model',{'provider':'codex'}),('tokens',0),('brief','Inherited model prompt'),('ownerVariant',None),('ownerVariant',{'id':'not-a-uuid','sha256':'c'*64}),('ownerVariant',{'id':str(uuid.uuid4()).upper(),'sha256':'C'*64})]:
   request=self.owner_request();request[key]=value
   with self.assertRaises((worker.WorkerError,ValueError)):worker.stage(self.root,self.folder,request)
   self.assertEqual(list(self.folder.iterdir()),[])
 def test_forged_owner_origin_or_request_cannot_rebind_a_staged_patch(self):
  request=self.owner_request();manifest=worker.stage(self.root,self.folder,request)
  original=request['ownerVariant'].copy();manifest['ownerVariant']={**original,'sha256':'d'*64}
  (self.folder/'manifest.json').write_bytes(worker.encoded(manifest));request['manifestHash']=worker.digest((self.folder/'manifest.json').read_bytes())
  with self.assertRaises(worker.WorkerError):worker.check(self.folder,request)
  manifest['ownerVariant']=original;(self.folder/'manifest.json').write_bytes(worker.encoded(manifest));request['manifestHash']=worker.digest((self.folder/'manifest.json').read_bytes())
  request['ownerVariant']={**original,'id':str(uuid.uuid4()).upper()}
  with self.assertRaises(worker.WorkerError):worker.build(self.root,self.folder,request,runner=self.fake_compile)
  self.assertFalse((self.folder/'UIWorkerPreview.app').exists())

 def test_new_previews_default_to_complete_character_three_and_keep_six_readable(self):
  sources=worker.source_hashes(self.root)
  self.assertEqual(set(sources),set(worker.GREETING_SOURCES))
  request={**self.request,'sources':sources}
  manifest=worker.stage(self.root,self.folder,request)
  self.assertEqual(manifest['version'],3)
  self.assertNotIn('ButlerArmRig.swift',manifest['files'])
  self.assertNotIn('ButlerAttachedRig.swift',manifest['files'])
  request['manifestHash']=worker.digest((self.folder/'manifest.json').read_bytes())
  def current_compile(args,path,env):
   self.assertIn('UI_WORKER_ART_V3',args)
   for flag in ['UI_WORKER_ART_V4','UI_WORKER_ART_V5','UI_WORKER_ART_V6']:self.assertNotIn(flag,args)
   return self.fake_compile(args,path,env)
  self.assertEqual(worker.build(self.root,self.folder,request,runner=current_compile)['version'],3)
  self.assertEqual(worker.contract(self.request)[0],6)
 def test_historical_six_wave_contract_selects_only_exact_extra_asset_and_flags(self):
  self.stage()
  def current_compile(args,path,env):
   self.assertIn('UI_WORKER_ART_V3',args);self.assertIn('UI_WORKER_ART_V4',args);self.assertIn('UI_WORKER_ART_V5',args);self.assertIn('UI_WORKER_ART_V6',args);return self.fake_compile(args,path,env)
  receipt=worker.build(self.root,self.folder,self.request,runner=current_compile)
  self.assertEqual(receipt['version'],6)
  name='UIWorkerPreview.app/Contents/Resources/ButlerGreeting-v4.png'
  self.assertEqual(receipt['files'][name],worker.digest((self.root/'macOS/BeanieKit/Resources/ButlerGreeting-v4.png').read_bytes()))

 def test_historical_greeting_contract_uses_no_articulated_source_or_flag(self):
  sources={k:v for k,v in self.request['sources'].items() if k in worker.GREETING_SOURCES}
  folder=self.folder/'version-three';folder.mkdir();request={**self.request,'sources':sources}
  manifest=worker.stage(self.root,folder,request);request['manifestHash']=worker.digest((folder/'manifest.json').read_bytes())
  self.assertEqual(manifest['version'],3);self.assertNotIn('ButlerArmRig.swift',manifest['files'])
  def historical(args,path,env):
   self.assertIn('UI_WORKER_ART_V3',args);self.assertNotIn('UI_WORKER_ART_V4',args)
   return self.fake_compile(args,path,env)
  self.assertEqual(worker.build(self.root,folder,request,runner=historical)['version'],3)
 def test_articulated_source_is_bound_to_review_and_changes_prevent_compile(self):
  manifest=self.stage();self.assertEqual(manifest['version'],6)
  self.assertIn('ButlerArmRig.swift',manifest['files'])
  (self.root/'macOS/BeanieKit/ButlerArmRig.swift').write_text('changed after review')
  def forbidden(*args):self.fail('Changed rig reached compiler')
  with self.assertRaises(worker.WorkerError):worker.build(self.root,self.folder,self.request,runner=forbidden)
  self.assertFalse((self.folder/'build-receipt.json').exists())

 def test_historical_four_keeps_exact_six_sources_and_no_contact_flag(self):
  request={**self.request,'sources':{k:v for k,v in self.request['sources'].items() if k in worker.RIGGED_SOURCES}}
  folder=self.folder/'version-four';folder.mkdir();manifest=worker.stage(self.root,folder,request)
  request['manifestHash']=worker.digest((folder/'manifest.json').read_bytes())
  self.assertEqual(manifest['version'],4);self.assertNotIn('ButlerContactRig.swift',manifest['files'])
  def historical(args,path,env):
   self.assertIn('UI_WORKER_ART_V4',args);self.assertNotIn('UI_WORKER_ART_V5',args)
   return self.fake_compile(args,path,env)
  self.assertEqual(worker.build(self.root,folder,request,runner=historical)['version'],4)
 def test_contact_source_is_bound_and_tamper_cannot_relabel_historical_four(self):
  self.stage();(self.folder/'ButlerContactRig.swift').write_text('changed')
  with self.assertRaises(worker.WorkerError):worker.check(self.folder,self.request)
  self.assertFalse((self.folder/'UIWorkerPreview.app').exists())
  for key in ['macOS/BeanieKit/ButlerArmRig.swift','macOS/BeanieKit/ButlerContactRig.swift','macOS/BeanieKit/ButlerAttachedRig.swift']:
   partial={k:v for k,v in self.request['sources'].items() if k!=key}
   if not key.endswith('ButlerAttachedRig.swift'):
    with self.assertRaises(worker.WorkerError):worker.contract({'sources':partial})
   else:self.assertEqual(worker.contract({'sources':partial})[0],5)

 def test_historical_five_keeps_exact_contact_source_flags_without_new_rest_or_timing(self):
  request={**self.request,'sources':{k:v for k,v in self.request['sources'].items() if k in worker.CONTACT_SOURCES}}
  folder=self.folder/'version-five';folder.mkdir();manifest=worker.stage(self.root,folder,request)
  request['manifestHash']=worker.digest((folder/'manifest.json').read_bytes())
  self.assertEqual(manifest['version'],5);self.assertNotIn('ButlerAttachedRig.swift',manifest['files'])
  def historical(args,path,env):
   self.assertIn('UI_WORKER_ART_V5',args);self.assertNotIn('UI_WORKER_ART_V6',args)
   return self.fake_compile(args,path,env)
  self.assertEqual(worker.build(self.root,folder,request,runner=historical)['version'],5)
 def test_attached_source_changed_after_approval_cannot_reach_compiler(self):
  self.stage();(self.root/'macOS/BeanieKit/ButlerAttachedRig.swift').write_text('changed after exact review')
  def forbidden(*args):self.fail('Changed attached rig reached compiler')
  with self.assertRaises(worker.WorkerError):worker.build(self.root,self.folder,self.request,runner=forbidden)
  self.assertFalse((self.folder/'UIWorkerPreview.app').exists())
