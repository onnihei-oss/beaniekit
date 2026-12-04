#!/usr/bin/env python3
"""One exact, isolated SwiftUI compile. Generated binaries are never launched here."""
import argparse,ctypes,unicodedata,hashlib,importlib.util,json,os,platform,plistlib,re,resource,selectors,signal,stat,subprocess,sys,time,uuid
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
SOURCES=['creative/SourcePreviewMain.swift','creative/source_preview.py','roundtable/live_service.py']
DEVELOPER=Path('/Applications/Xcode.app/Contents/Developer')
TOOLCHAIN=DEVELOPER/'Toolchains/XcodeDefault.xctoolchain/usr/bin'
SDK=DEVELOPER/'Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk'
ENTITLEMENTS={'com.apple.security.app-sandbox':True}
class PreviewError(Exception):pass

def digest(data):return hashlib.sha256(data).hexdigest()
def encoded(value):return json.dumps(value,sort_keys=True,ensure_ascii=False,separators=(',',':')).encode()
def stamp(s):return s.st_dev,s.st_ino,s.st_size,s.st_nlink,s.st_mode,s.st_mtime_ns,s.st_ctime_ns
def directory(path):
 if not path.is_absolute() or '..' in path.parts:raise PreviewError('Invalid private path')
 fd=os.open('/',os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW)
 try:
  for part in path.parts[1:]:
   other=os.open(part,os.O_RDONLY|os.O_DIRECTORY|os.O_NOFOLLOW,dir_fd=fd);os.close(fd);fd=other
  return fd
 except BaseException:os.close(fd);raise

def read(path,cap=131072):
 parent=directory(path.parent)
 try:fd=os.open(path.name,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK,dir_fd=parent)
 finally:os.close(parent)
 try:
  before=os.fstat(fd)
  if not stat.S_ISREG(before.st_mode) or before.st_nlink!=1 or not 0<=before.st_size<=cap:raise PreviewError('Not a bounded regular file')
  chunks=[];remaining=before.st_size
  while remaining:
   chunk=os.read(fd,min(65536,remaining))
   if not chunk:raise PreviewError('Short read')
   chunks.append(chunk);remaining-=len(chunk)
  if stamp(before)!=stamp(os.fstat(fd)) or stamp(before)!=stamp(path.lstat()):raise PreviewError('Input changed while reading')
  return b''.join(chunks)
 finally:os.close(fd)
def write(path,data):
 parent=directory(path.parent)
 try:fd=os.open(path.name,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o600,dir_fd=parent)
 finally:os.close(parent)
 with os.fdopen(fd,'wb') as handle:handle.write(data);handle.flush();os.fsync(handle.fileno())
def mkdir(path):
 parent=directory(path.parent)
 try:os.mkdir(path.name,0o700,dir_fd=parent)
 finally:os.close(parent)
def strict_object(pairs):
 value={}
 for key,item in pairs:
  if key in value:raise PreviewError('Duplicate request field')
  value[key]=item
 return value

def request(raw,folder):
 value=json.loads(raw,object_pairs_hook=strict_object)
 keys={'version','id','sourceID','sourceRevision','sourceManifestHash','baseHash','candidateHash','patchHash','candidate','viewType','sources','deadlineNanoseconds','bootSessionID'}
 if not isinstance(value,dict) or set(value)!=keys or type(value['version']) is not int or value['version']!=1:raise PreviewError('Unsupported compile request')
 for key in ['id','sourceID']:
  if str(uuid.UUID(value[key])).upper()!=value[key]:raise PreviewError('Invalid source/build identity')
 if folder!=ROOT/'local-data/source-previews'/value['id']:raise PreviewError('Unexpected compile location')
 if type(value['sourceRevision']) is not int or value['sourceRevision']<1 or not re.fullmatch(r'[A-Z][A-Za-z0-9_]{0,63}',value['viewType']):raise PreviewError('Choose a simple standalone View type')
 if not isinstance(value['candidate'],str) or len(value['candidate'].encode())>24576:raise PreviewError('Candidate too large')
 for key in ['sourceManifestHash','baseHash','candidateHash','patchHash']:
  if not isinstance(value[key],str) or not re.fullmatch('[0-9a-f]{64}',value[key]):raise PreviewError('Invalid hash')
 if not isinstance(value['sources'],dict) or set(value['sources'])!=set(SOURCES):raise PreviewError('Unknown compiler contract')
 check_sources(value);check_source_patch(value)
 return value

def check_sources(value):
 for name in SOURCES:
  if digest(read(ROOT/name))!=value['sources'][name]:raise PreviewError('Trusted compiler input changed')
def check_source_patch(value):
 folder=ROOT/'local-data/source-worker'/value['sourceID'];raw=read(folder/'manifest.json',4096)
 if digest(raw)!=value['sourceManifestHash']:raise PreviewError('Source manifest changed')
 manifest=json.loads(raw,object_pairs_hook=strict_object)
 expected={'base.swift':value['baseHash'],'candidate.swift':value['candidateHash'],'change.patch':value['patchHash']}
 if manifest.get('version')!=1 or manifest.get('kind')!='swift' or manifest.get('jobID')!=value['sourceID'] or manifest.get('files')!=expected:raise PreviewError('Source evidence differs')
 for name,h in expected.items():
  if digest(read(folder/name,65536))!=h:raise PreviewError('Source patch changed')
 if value['candidate'].encode()!=read(folder/'candidate.swift',24576):raise PreviewError('Reviewed candidate differs')

def quote(value):return json.dumps(str(value),ensure_ascii=False)
def folder_forms(folder):
 # macOS callers may report NFC or NFD. Grant only spellings whose pinned
 # no-follow directory walk reaches this exact selected attempt inode.
 fd=directory(folder)
 try:expected=os.fstat(fd)
 finally:os.close(fd)
 result=[]
 for name in sorted({str(folder),unicodedata.normalize('NFC',str(folder)),unicodedata.normalize('NFD',str(folder))}):
  try:other=directory(Path(name))
  except OSError:continue
  try:actual=os.fstat(other)
  finally:os.close(other)
  if (actual.st_dev,actual.st_ino)==(expected.st_dev,expected.st_ino):result.append(Path(name))
 if not result:raise PreviewError('Cannot identify private attempt directory')
 return result

def scratch_folder(identity):
 # Installed SwiftToolsSupport traps with non-ASCII TMPDIR even outside sandbox.
 # Fixed ASCII spelling, one exclusive private folder per consumed build approval.
 if str(uuid.UUID(identity)).upper()!=identity:raise PreviewError("Invalid scratch identity")
 return Path("/private/tmp")/("beaniekit-source-build-"+identity)

def compiler_profile(folder,scratch):
 # No user files, network, package hooks or arbitrary executable/plugin paths.
 forms=folder_forms(folder)
 readpaths=['/System','/usr/lib','/usr/share','/Library/Apple','/Applications/Xcode.app/Contents','/private/var/db/timezone','/dev/null','/dev/urandom','/dev/random']+list(map(str,forms))+[str(scratch)]
 tools=['swift-driver','swift-frontend','clang','ld','swift-autolink-extract']
 rules=['(version 1)','(deny default)','(allow process-fork)','(allow process-exec '+' '.join('(literal '+quote(TOOLCHAIN/name)+')' for name in tools)+')','(allow sysctl-read)',
  '(allow file-read* '+' '.join('(subpath '+quote(p)+')' for p in readpaths)+' '+' '.join('(path-ancestors '+quote(p)+')' for p in forms+[scratch])+' (path-ancestors '+quote(DEVELOPER)+'))',
  '(allow file-map-executable '+' '.join('(subpath '+quote(p)+')' for p in readpaths)+')',
  '(allow file-write* '+' '.join('(subpath '+quote(form/p)+')' for form in forms for p in ['home','tmp','ModuleCache','SourcePreview.app/Contents/MacOS'])+' (subpath '+quote(scratch/'tmp')+') (literal "/dev/null"))',
  '(allow mach-lookup (global-name "com.apple.system.logger"))','(allow signal (target self))']
 return ''.join(rules).encode()

def signer_profile(folder,scratch):
 forms=folder_forms(folder)
 reads=['/System','/usr/lib','/usr/share','/Library/Apple','/Applications/Xcode.app/Contents','/private/var/db/timezone','/dev/null','/dev/urandom','/dev/random']+[str(form/p) for form in forms for p in ['SourcePreview.app','preview.entitlements','home','tmp']]
 tools=['/usr/bin/codesign','/usr/bin/codesign_allocate','/usr/bin/xcrun',str(TOOLCHAIN/'codesign_allocate')]
 reads+=tools+[str(scratch)]
 return ('(version 1)(deny default)(allow file-read-metadata '+' '.join('(literal '+quote(p)+')' for p in forms)+')(allow process-fork)(allow process-exec '+' '.join('(literal '+quote(p)+')' for p in tools)+')(allow sysctl-read)(allow file-read* '+' '.join('(subpath '+quote(p)+')' for p in reads)+' '+' '.join('(path-ancestors '+quote(p)+')' for p in forms+[scratch])+')(allow file-map-executable '+' '.join('(subpath '+quote(p)+')' for p in reads)+')(allow file-write* '+' '.join('(subpath '+quote(form/p)+')' for form in forms for p in ['SourcePreview.app','tmp'])+' (subpath '+quote(scratch/'tmp')+') (literal "/dev/null"))(allow mach-lookup (global-name "com.apple.system.logger"))(allow signal (target self))').encode()

def process_group_bytes():
 # Only this helper's isolated group, never a machine-wide process inventory.
 library=ctypes.CDLL('/usr/lib/libproc.dylib',use_errno=True)
 members=(ctypes.c_int*256)();library.proc_listpids.argtypes=[ctypes.c_uint32,ctypes.c_uint32,ctypes.c_void_p,ctypes.c_int];library.proc_listpids.restype=ctypes.c_int
 size=library.proc_listpids(2,os.getpgrp(),members,ctypes.sizeof(members))
 if size<=0 or size>=ctypes.sizeof(members) or size%ctypes.sizeof(ctypes.c_int):raise PreviewError('Cannot bound compile process group')
 class Usage(ctypes.Structure):
  _fields_=[('uuid',ctypes.c_uint8*16)]+[(name,ctypes.c_uint64) for name in ['user','system','idle','interrupt','pageins','wired','resident','footprint','start','exit']]
 library.proc_pid_rusage.argtypes=[ctypes.c_int,ctypes.c_int,ctypes.c_void_p];library.proc_pid_rusage.restype=ctypes.c_int
 total=0;pids=[]
 for pid in members[:size//ctypes.sizeof(ctypes.c_int)]:
  if pid<=0:continue
  usage=Usage()
  if library.proc_pid_rusage(pid,0,ctypes.byref(usage))!=0:
   if ctypes.get_errno()==3:continue
   raise PreviewError('Cannot inspect compile resource use')
  total+=usage.footprint;pids.append(pid)
 return total,pids

def supervise(args,folder,env,deadline,clock,limit=8192):
 if os.getpgrp()!=os.getpid():raise PreviewError('Compile supervisor needs its isolated process group')
 def limits():
  resource.setrlimit(resource.RLIMIT_CPU,(60,60));resource.setrlimit(resource.RLIMIT_FSIZE,(67108864,67108864));resource.setrlimit(resource.RLIMIT_NOFILE,(256,256))
 p=subprocess.Popen(args,cwd=folder,env=env,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,preexec_fn=limits)
 selector=None
 try:
  selector=selectors.DefaultSelector();os.set_blocking(p.stdout.fileno(),False);selector.register(p.stdout,selectors.EVENT_READ)
  output=bytearray();state='succeeded';peak=0;sample=0
  while selector.get_map() or p.poll() is None:
   if clock()>=deadline:state='timedOut';break
   if clock()>=sample:
    memory,_=process_group_bytes();peak=max(peak,memory);sample=clock()+.2
    if memory>1_073_741_824:state='resourceLimit';break
   for key,_ in selector.select(.05):
    block=os.read(key.fileobj.fileno(),8192)
    if not block:selector.unregister(key.fileobj);continue
    left=limit-len(output);output.extend(block[:left])
    if len(block)>left:state='outputLimit';break
   if state!='succeeded':break
  if p.poll() is None:
   _,members=process_group_bytes()
   for pid in members:
    if pid!=os.getpid():
     try:os.kill(pid,signal.SIGTERM)
     except ProcessLookupError:pass
   try:p.wait(timeout=.5)
   except subprocess.TimeoutExpired:
    _,members=process_group_bytes()
    for pid in members:
     if pid!=os.getpid():
      try:os.kill(pid,signal.SIGKILL)
      except ProcessLookupError:pass
    p.wait(timeout=2)
  return dict(state=state,exitCode=p.wait(),output=bytes(output),peakGroupBytes=peak)
 finally:
  try:
   try:
    if selector is not None:selector.close()
   finally:p.stdout.close()
  finally:
   try:
    _,members=process_group_bytes()
    for pid in members:
     if pid!=os.getpid():
      try:os.kill(pid,signal.SIGKILL)
      except ProcessLookupError:pass
    if p.poll() is None:p.wait(timeout=2)
   except BaseException:
    # If group enumeration itself is unavailable, fail closed with the whole
    # private group. No receipt can follow; the native bridge retains failure.
    os.killpg(os.getpgrp(),signal.SIGKILL)
    raise

def build(folder,value,clock_module):
 check_sources(value);check_source_patch(value)
 scratch=scratch_folder(value['id']);mkdir(scratch);mkdir(scratch/'tmp')
 write(folder/'compiler-scratch.txt',str(scratch).encode())
 for name in ['home','tmp','ModuleCache','SourcePreview.app','SourcePreview.app/Contents','SourcePreview.app/Contents/MacOS']:mkdir(folder/name)
 candidate=value['candidate'].encode();template=read(ROOT/'creative/SourcePreviewMain.swift',16384)
 if template.count(b'__BEANIEKIT_VIEW_TYPE__')!=1:raise PreviewError('Unexpected trusted harness')
 harness=template.replace(b'__BEANIEKIT_VIEW_TYPE__',value['viewType'].encode())
 inputs={'Candidate.swift':candidate,'PreviewMain.swift':harness,'compile.sb':compiler_profile(folder,scratch),'sign.sb':signer_profile(folder,scratch),'preview.entitlements':plistlib.dumps(ENTITLEMENTS)}
 info={'CFBundleExecutable':'SourcePreview','CFBundleIdentifier':'local.beaniekit.source-preview.'+value['id'].lower(),'CFBundleName':'BeanieKit source preview','CFBundlePackageType':'APPL','LSMinimumSystemVersion':'14.0','LSUIElement':True,'NSHighResolutionCapable':True}
 inputs['SourcePreview.app/Contents/Info.plist']=plistlib.dumps(info)
 for name,data in inputs.items():write(folder/name,data)
 env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin','DEVELOPER_DIR':str(DEVELOPER),'HOME':str(folder/'home'),'TMPDIR':str(scratch/'tmp')+'/','CLANG_MODULE_CACHE_PATH':str(folder/'ModuleCache')}
 arch=platform.machine()
 if arch not in ['arm64','x86_64']:raise PreviewError('Unsupported native architecture')
 binary=folder/'SourcePreview.app/Contents/MacOS/SourcePreview'
 args=['/usr/bin/sandbox-exec','-f',str(folder/'compile.sb'),str(TOOLCHAIN/'swiftc'),'-target',arch+'-apple-macos14.0','-sdk',str(SDK),'-parse-as-library','-module-cache-path',str(folder/'ModuleCache'),str(folder/'Candidate.swift'),str(folder/'PreviewMain.swift'),'-o',str(binary)]
 end=clock_module.request_deadline(value,120)
 result=supervise(args,folder,env,end,clock_module.continuous_seconds)
 write(folder/'build.log',result.pop('output'));write(folder/'compile-result.json',encoded(result))
 if result['state']!='succeeded' or result['exitCode']!=0 or clock_module.continuous_seconds()>=end:raise PreviewError('Compiler failed or exceeded its resource/deadline bound')
 for name,data in inputs.items():
  if read(folder/name,65536)!=data:raise PreviewError('Compile inputs changed')
 # Fixed local ad-hoc signature only. No identity/keychain/network lookup.
 sign=['/usr/bin/sandbox-exec','-f',str(folder/'sign.sb'),'/usr/bin/codesign','--force','--sign','-','--timestamp=none','--options','runtime','--entitlements',str(folder/'preview.entitlements'),str(folder/'SourcePreview.app')]
 signed=supervise(sign,folder,env,end,clock_module.continuous_seconds)
 write(folder/'sign.log',signed.pop('output'))
 if signed['state']!='succeeded' or signed['exitCode']!=0:raise PreviewError('Local preview signature failed')
 verified=supervise(['/usr/bin/sandbox-exec','-f',str(folder/'sign.sb'),'/usr/bin/codesign','--verify','--strict',str(folder/'SourcePreview.app')],folder,env,end,clock_module.continuous_seconds)
 if verified['state']!='succeeded' or verified['exitCode']!=0:raise PreviewError('Preview signature did not verify')
 entitlement_result=supervise(['/usr/bin/sandbox-exec','-f',str(folder/'sign.sb'),'/usr/bin/codesign','-d','--entitlements','-','--xml',str(folder/'SourcePreview.app')],folder,env,end,clock_module.continuous_seconds)
 entitlement_bytes=entitlement_result['output'];start=entitlement_bytes.find(b'<?xml');finish=entitlement_bytes.find(b'</plist>',start)
 if entitlement_result['state']!='succeeded' or entitlement_result['exitCode']!=0 or start<0 or finish<0 or plistlib.loads(entitlement_bytes[start:finish+8])!=ENTITLEMENTS:raise PreviewError('Executed signature entitlements differ from the fixed contract')
 write(folder/'signature-entitlements.plist',plistlib.dumps(ENTITLEMENTS))
 check_sources(value);check_source_patch(value)
 for name,data in inputs.items():
  if read(folder/name,65536)!=data:raise PreviewError('Compile inputs changed before receipt')
 outputs=['SourcePreview.app/Contents/MacOS/SourcePreview','SourcePreview.app/Contents/Info.plist','SourcePreview.app/Contents/_CodeSignature/CodeResources','Candidate.swift','PreviewMain.swift','compile.sb','sign.sb','preview.entitlements','build.log','compile-result.json','sign.log','signature-entitlements.plist','compiler-scratch.txt']
 receipt={'version':1,'id':value['id'],'sourceID':value['sourceID'],'sourceRevision':value['sourceRevision'],'sourceManifestHash':value['sourceManifestHash'],'candidateHash':value['candidateHash'],'viewType':value['viewType'],'sources':value['sources'],'files':{name:digest(read(folder/name,67108864)) for name in outputs},'generatedCodeExecuted':False,'installed':False,'runtimeApprovalAvailable':False}
 if clock_module.continuous_seconds()>=end:raise PreviewError('Build completed after deadline')
 write(folder/'build-receipt.json',encoded(receipt));return receipt

def main():
 parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('--request',type=Path,required=True);parser.add_argument('--approved-sha256',required=True);args=parser.parse_args()
 try:
  if os.getpgrp()!=os.getpid():os.setsid()
  path=args.request.resolve()
  if args.request.is_symlink():raise PreviewError('Redirected request')
  raw=read(path);folder=path.parent
  if digest(raw)!=args.approved_sha256 or path.name!='build-request.json':raise PreviewError('Exact compile request mismatch')
  value=request(raw,folder);write(folder/'compile-consumed',args.approved_sha256.encode())
  spec=importlib.util.spec_from_file_location('source_preview_clock',ROOT/'roundtable/live_service.py');module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module)
  module.request_deadline(value,120);result=build(folder,value,module)
  print(json.dumps({'state':'built','id':result['id']}));return 0
 except (PreviewError,OSError,ValueError,KeyError,TypeError,subprocess.SubprocessError,RuntimeError):
  print(json.dumps({'error':'Source compilation stopped. Partial files retained; no retry, launch, apply or installation.'}));return 1
if __name__=='__main__':raise SystemExit(main())
