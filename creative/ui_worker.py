#!/usr/bin/env python3
"""Fixed UI implementation renderer/build helper. Never runs models or model-written code."""
import argparse,difflib,hashlib,importlib.util,json,os,platform,plistlib,stat,subprocess,sys,unicodedata,uuid
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
LEGACY_SOURCES=['Sources/BeanieKitCore/UIWorkerStyle.swift','macOS/BeanieKit/UIWorkerDesign.swift','macOS/BeanieKit/UIWorkerCandidateSurface.swift','creative/PreviewMain.swift','macOS/BeanieKit/Resources/ButlerPortrait-v1.png','creative/ui_worker.py','roundtable/live_service.py']
LEGACY_ANIMATION_ASSETS=['ButlerThinking-v2.png','ButlerWave-v2.png','ButlerGreeting-v3.png']
ANIMATION_ASSETS=LEGACY_ANIMATION_ASSETS+['ButlerGreeting-v4.png']
LEGACY_ANIMATED_SOURCES=LEGACY_SOURCES+['macOS/BeanieKit/ButlerSpritePortrait.swift']+['macOS/BeanieKit/Resources/'+name for name in LEGACY_ANIMATION_ASSETS]
GREETING_SOURCES=LEGACY_SOURCES+['macOS/BeanieKit/ButlerSpritePortrait.swift']+['macOS/BeanieKit/Resources/'+name for name in ANIMATION_ASSETS]
RIGGED_SOURCES=GREETING_SOURCES+["macOS/BeanieKit/ButlerArmRig.swift"]
CONTACT_SOURCES=RIGGED_SOURCES+["macOS/BeanieKit/ButlerContactRig.swift"]
ATTACHED_SOURCES=CONTACT_SOURCES+["macOS/BeanieKit/ButlerAttachedRig.swift"]
SOURCES=GREETING_SOURCES
LEGACY_STAGED={'UIWorkerStyle.swift':LEGACY_SOURCES[0],'base.swift':LEGACY_SOURCES[1],'UIWorkerCandidateSurface.swift':LEGACY_SOURCES[2],'PreviewMain.swift':LEGACY_SOURCES[3],'Butler.png':LEGACY_SOURCES[4]}
GREETING_STAGED={**LEGACY_STAGED,'ButlerSpritePortrait.swift':'macOS/BeanieKit/ButlerSpritePortrait.swift',**{name:'macOS/BeanieKit/Resources/'+name for name in ANIMATION_ASSETS}}
RIGGED_STAGED={**GREETING_STAGED,'ButlerArmRig.swift':'macOS/BeanieKit/ButlerArmRig.swift'}
CONTACT_STAGED={**RIGGED_STAGED,'ButlerContactRig.swift':'macOS/BeanieKit/ButlerContactRig.swift'}
ATTACHED_STAGED={**CONTACT_STAGED,'ButlerAttachedRig.swift':'macOS/BeanieKit/ButlerAttachedRig.swift'}
STAGED=GREETING_STAGED
LEGACY_ANIMATED_STAGED={k:v for k,v in GREETING_STAGED.items() if k!='ButlerGreeting-v4.png'}

def contract(request):
 sources=request.get('sources') if isinstance(request,dict) else None
 if not isinstance(sources,dict):raise WorkerError('Missing exact renderer contract')
 keys=set(sources)
 if keys==set(LEGACY_SOURCES):return 1,LEGACY_SOURCES,LEGACY_STAGED
 if keys==set(LEGACY_ANIMATED_SOURCES):return 2,LEGACY_ANIMATED_SOURCES,LEGACY_ANIMATED_STAGED
 if keys==set(GREETING_SOURCES):return 3,GREETING_SOURCES,GREETING_STAGED
 if keys==set(RIGGED_SOURCES):return 4,RIGGED_SOURCES,RIGGED_STAGED
 if keys==set(CONTACT_SOURCES):return 5,CONTACT_SOURCES,CONTACT_STAGED
 if keys==set(ATTACHED_SOURCES):return 6,ATTACHED_SOURCES,ATTACHED_STAGED
 raise WorkerError('Unsupported renderer contract')
class WorkerError(Exception):pass

def digest(data):return hashlib.sha256(data).hexdigest()
def read(path,cap=48_000):
 if path.resolve()!=path:raise WorkerError('Redirected candidate path')
 fd=os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
 try:
  before=os.fstat(fd)
  if not stat.S_ISREG(before.st_mode) or before.st_nlink!=1 or before.st_size>cap:raise WorkerError('Not a bounded regular file')
  chunks=[];remaining=before.st_size
  while remaining:
   data=os.read(fd,min(65536,remaining))
   if not data:raise WorkerError('Short read')
   chunks.append(data);remaining-=len(data)
  after=os.fstat(fd)
  if (before.st_size,before.st_mtime_ns,before.st_ctime_ns)!=(after.st_size,after.st_mtime_ns,after.st_ctime_ns):raise WorkerError('Candidate changed while reading')
  return b''.join(chunks)
 finally:os.close(fd)
def write(path,data):
 fd=os.open(path,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o600)
 with os.fdopen(fd,'wb') as file:file.write(data);file.flush();os.fsync(file.fileno())
def encoded(value):return json.dumps(value,sort_keys=True,indent=2,ensure_ascii=False).encode()+b'\n'
def owner_origin(request):
 if 'ownerVariant' not in request:return None
 value=request['ownerVariant']
 if set(request) not in [{'id','sources','style','ownerVariant'},{'id','sources','style','ownerVariant','manifestHash'}]:raise WorkerError('Owner build cannot contain model or extra fields')
 if not isinstance(value,dict) or set(value)!={'id','sha256'}:raise WorkerError('Invalid owner variant origin')
 if not isinstance(value['id'],str) or str(uuid.UUID(value['id'])).upper()!=value['id']:raise WorkerError('Invalid owner variant identity')
 if not isinstance(value['sha256'],str) or len(value['sha256'])!=64 or any(c not in '0123456789abcdef' for c in value['sha256']):raise WorkerError('Invalid owner variant hash')
 return value
def style(value):
 if not isinstance(value,dict) or set(value)!={'version','headline','subtitle','layout','density','accent','butlerSize'}:raise WorkerError('Unsupported design fields')
 if type(value['version']) is not int or value['version']!=1 or type(value['butlerSize']) is not int or value['butlerSize'] not in [56,64,72,80]:raise WorkerError('Unsupported design version/size')
 for name,cap in [('headline',96),('subtitle',180)]:
  text=value[name]
  if not isinstance(text,str) or not text.strip() or len(text.encode())>cap or any(unicodedata.category(c).startswith('C') for c in text):raise WorkerError('Invalid design text')
 if value['layout'] not in ['split','stacked'] or value['density'] not in ['compact','comfortable'] or value['accent'] not in ['teal','brass']:raise WorkerError('Unsupported design choice')
 return value

def literal(text):
 # Swift interpolation begins with a backslash, so quote and backslash are always escaped.
 values=[]
 for char in text:
  if char=='\\':values.append('\\\\')
  elif char=='"':values.append('\\"')
  elif 32<=ord(char)<=126:values.append(char)
  else:values.append('\\u{%x}'%ord(char))
 return '"'+''.join(values)+'"'

def patch(base,candidate):
 return ''.join(difflib.unified_diff(base.decode().splitlines(True),candidate.decode().splitlines(True),fromfile='a/macOS/BeanieKit/UIWorkerDesign.swift',tofile='b/macOS/BeanieKit/UIWorkerDesign.swift')).encode()
def source(value):
 value=style(value)
 args=', '.join(name+': '+(str(value[name]) if type(value[name]) is int else literal(value[name])) for name in ['version','headline','subtitle','layout','density','accent','butlerSize'])
 return ('#if !UI_WORKER_STANDALONE\nimport BeanieKitCore\n#endif\n\n// Generated appearance candidate; owner visual review pending.\nenum UIWorkerDesign {\n    static let proposal = UIWorkerStyle('+args+')\n}\n').encode()
def source_hashes(root,request=None):
 names=SOURCES if request is None else contract(request)[1]
 return {name:digest(read(root/name,4_194_304 if name.endswith('.png') else 48_000)) for name in names}
def stage(root,folder,request):
 origin=owner_origin(request);value=style(request['style']);version,names,staged=contract(request)
 if request['sources']!=source_hashes(root,request):raise WorkerError('Base changed since exact review')
 files={}
 for dest,name in staged.items():files[dest]=read(root/name,4_194_304 if name.endswith('.png') else 48_000)
 files['UIWorkerDesign.swift']=source(value)
 files['change.patch']=patch(files['base.swift'],files['UIWorkerDesign.swift'])
 for name,data in files.items():write(folder/name,data)
 manifest={'version':version,'id':request['id'],'style':value,'sourceHashes':request['sources'],'files':{name:digest(data) for name,data in files.items()},'ownerReview':'pending','scope':'One appearance file only; no automatic apply or install'}
 if origin is not None:manifest['ownerVariant']=origin
 write(folder/'manifest.json',encoded(manifest))
 return manifest

def check(folder,request):
 origin=owner_origin(request)
 raw=read(folder/'manifest.json',16_384)
 if digest(raw)!=request['manifestHash']:raise WorkerError('Manifest changed since review')
 manifest=json.loads(raw);version,names,staged=contract(request)
 if manifest.get('ownerVariant')!=origin:raise WorkerError('Owner variant provenance changed')
 if type(manifest.get('version')) is not int or manifest['version']!=version:raise WorkerError('Renderer contract version changed')
 if manifest['id']!=request['id'] or manifest['style']!=style(request['style']) or manifest['sourceHashes']!=request['sources']:raise WorkerError('Candidate provenance changed')
 if set(manifest['files'])!=set(staged)|{'UIWorkerDesign.swift','change.patch'}:raise WorkerError('Unsupported candidate files')
 for name,expected in manifest['files'].items():
  data=read(folder/name,4_194_304 if name.endswith('.png') else 48_000)
  if digest(data)!=expected:raise WorkerError('Candidate file changed since review')
 for name,original in staged.items():
  if manifest['files'][name]!=request['sources'][original]:raise WorkerError('Trusted snapshot differs from reviewed source')
 if read(folder/'change.patch')!=patch(read(folder/'base.swift'),read(folder/'UIWorkerDesign.swift')):raise WorkerError('Displayed patch differs from generated source')
 if read(folder/'UIWorkerDesign.swift')!=source(manifest['style']):raise WorkerError('Generated Swift must match validated appearance exactly')
 return manifest

def bounded_compiler(args,folder,env):
 # Reuse the existing drained process primitive. Neither import nor this function calls a provider.
 spec=importlib.util.spec_from_file_location('ui_worker_process_bounds',ROOT/'roundtable/live_service.py')
 module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
 return module.bounded_process(args,'',folder,env,110,limit=8192)

def build(root,folder,request,runner=bounded_compiler):
 manifest=check(folder,request);version,names,staged=contract(request)
 if source_hashes(root,request)!=request['sources']:raise WorkerError('Working base changed; build blocked')
 app=folder/'UIWorkerPreview.app';app.mkdir(mode=0o700)
 for name in ['Contents','Contents/MacOS','Contents/Resources']:(app/name).mkdir(mode=0o700)
 assets=ANIMATION_ASSETS if version in (3,4,5,6) else LEGACY_ANIMATION_ASSETS if version==2 else []
 for name in ['Butler.png']+assets:
  write(app/'Contents/Resources'/name,read(folder/name,4_194_304))
 info={'CFBundleExecutable':'UIWorkerPreview','CFBundleIdentifier':'local.beaniekit.ui-worker-preview','CFBundleName':'UI + Butler candidate','CFBundlePackageType':'APPL','LSMinimumSystemVersion':'14.0','NSHighResolutionCapable':True}
 if owner_origin(request) is not None:
  info['CFBundleIdentifier']='local.beaniekit.owner-preview.'+str(uuid.UUID(request['id'])).lower()
  info['CFBundleName']='Your UI + Butler preview'
 write(app/'Contents/Info.plist',plistlib.dumps(info))
 for name in ['home','tmp','ModuleCache']:(folder/name).mkdir(mode=0o700)
 env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin','DEVELOPER_DIR':'/Applications/Xcode.app/Contents/Developer','HOME':str(folder/'home'),'TMPDIR':str(folder/'tmp')+'/','CLANG_MODULE_CACHE_PATH':str(folder/'ModuleCache')}
 arch=platform.machine()
 if arch not in ['arm64','x86_64']:raise WorkerError('Unsupported native architecture')
 fixed=['UIWorkerStyle.swift','UIWorkerDesign.swift','UIWorkerCandidateSurface.swift','PreviewMain.swift']+(['ButlerSpritePortrait.swift'] if version>=2 else [])+(['ButlerArmRig.swift'] if version>=4 else [])+(['ButlerContactRig.swift'] if version>=5 else [])+(['ButlerAttachedRig.swift'] if version==6 else [])
 args=['/usr/bin/xcrun','swiftc','-target',arch+'-apple-macos14.0','-parse-as-library','-D','UI_WORKER_STANDALONE']
 if version>=2:args+=['-D','UI_WORKER_ANIMATED']
 if version in (3,4,5,6):args+=['-D','UI_WORKER_ART_V3']
 if version>=4:args+=['-D','UI_WORKER_ART_V4']
 if version>=5:args+=['-D','UI_WORKER_ART_V5']
 if version==6:args+=['-D','UI_WORKER_ART_V6']
 args+=['-module-cache-path',str(folder/'ModuleCache')]+[str(folder/name) for name in fixed]+['-o',str(app/'Contents/MacOS/UIWorkerPreview')]
 # Exactly four legacy, five sprite, six renderer4, seven renderer5 or eight renderer6 trusted inputs. No model-written code,
 # Package.swift/plugins/dependencies, source apply or installation.
 result=runner(args,folder,env)
 log=(result['stdout']+result['stderr']).encode()[:8192];write(folder/'build.log',log)
 if result['state']!='succeeded' or result['exitCode']!=0 or result.get('deadlineExceeded'):raise WorkerError('Native compilation failed; inspect retained build.log')
 check(folder,request)
 if source_hashes(root,request)!=request['sources']:raise WorkerError('Base changed during build; no success receipt')
 outputs=['UIWorkerPreview.app/Contents/MacOS/UIWorkerPreview','UIWorkerPreview.app/Contents/Info.plist','UIWorkerPreview.app/Contents/Resources/Butler.png']+['UIWorkerPreview.app/Contents/Resources/'+name for name in assets]
 receipt={'version':version,'id':request['id'],'manifestHash':request['manifestHash'],'compiler':'Installed Xcode via /usr/bin/xcrun swiftc; per-process configuration only','files':{name:digest(read(folder/name,16_777_216)) for name in outputs},'ownerReview':'pending','installed':False}
 if owner_origin(request) is not None:receipt['ownerVariant']=owner_origin(request)
 write(folder/'build-receipt.json',encoded(receipt));return receipt

def main():
 parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('action',choices=['stage','build']);parser.add_argument('--request',type=Path,required=True);parser.add_argument('--approved-sha256',required=True);args=parser.parse_args()
 try:
  if os.getpgrp()!=os.getpid():os.setsid()
  if args.request.is_symlink():raise WorkerError('Redirected request')
  # Foundation abbreviates /private/var to /var; compare the canonical selected workspace path.
  request_path=args.request.resolve()
  raw=read(request_path,16_384)
  if digest(raw)!=args.approved_sha256:raise WorkerError('Exact request digest mismatch')
  request=json.loads(raw);ident=str(uuid.UUID(request['id'])).upper()
  folder=ROOT/'local-data/ui-worker'/ident
  if request_path!=folder/(args.action+'-request.json') or folder.resolve()!=folder:raise WorkerError('Unapproved output location')
  write(folder/(args.action+'-consumed'),args.approved_sha256.encode())
  result=stage(ROOT,folder,request) if args.action=='stage' else build(ROOT,folder,request)
  print(json.dumps({'state':'staged' if args.action=='stage' else 'built','id':result['id']}));return 0
 except (WorkerError,OSError,ValueError,KeyError,TypeError,subprocess.SubprocessError):
  print(json.dumps({'error':'UI worker failed. Partial files retained; no automatic retry, source apply or installation.'}));return 1
if __name__=='__main__':raise SystemExit(main())
