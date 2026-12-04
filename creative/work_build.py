#!/usr/bin/env python3
"""Fixed reviewed local checks for an exact multi-file candidate; never run it."""
import argparse,hashlib,importlib.util,json,os,re,sys,uuid,shutil,stat
from pathlib import Path
from html.parser import HTMLParser
from urllib.parse import urlsplit,unquote
ROOT=Path(__file__).resolve().parents[1]
def load(name,path):
 spec=importlib.util.spec_from_file_location(name,path);module=importlib.util.module_from_spec(spec);spec.loader.exec_module(module);return module
core=load('work_compile_core',ROOT/'creative/source_preview.py')
SOURCES=['creative/work_build.py','creative/source_preview.py','roundtable/live_service.py']
DISK_BUDGET=402653184 #384MiB aggregate, sampled with the existing200ms resource monitor.
def enough_space(folder,scratch,minimum):
 return all(shutil.disk_usage(root).free>=minimum for root in (folder,scratch))
def tree_bytes(root):
 total=0;pending=[root];count=0
 while pending:
  with os.scandir(pending.pop()) as entries:
   for entry in entries:
    count+=1
    if count>50000:return DISK_BUDGET+1
    try:info=entry.stat(follow_symlinks=False)
    except FileNotFoundError:continue
    total+=max(info.st_size,info.st_blocks*512)
    if stat.S_ISDIR(info.st_mode):pending.append(Path(entry.path))
 return total
def budget_supervise(args,folder,scratch,env,end,clock):
 original_probe=core.process_group_bytes;disk_limited=[False]
 def monitored_probe():
  memory,members=original_probe()
  if tree_bytes(folder)+tree_bytes(scratch)>DISK_BUDGET or not enough_space(folder,scratch,67108864):
   disk_limited[0]=True;memory=2_147_483_648
  return memory,members
 core.process_group_bytes=monitored_probe
 try:result=core.supervise(args,folder,env,end,clock)
 finally:core.process_group_bytes=original_probe
 if disk_limited[0]:result['state']='diskLimit'
 return result
def valid_path(path):
 return isinstance(path,str) and len(path.encode())<=256 and not any(x in path for x in ('\\',':','\n','\r','\0')) and all(p and not p.startswith('.') and len(p.encode())<=96 for p in path.split('/'))
def check_sources(value):
 if not isinstance(value['sources'],dict) or set(value['sources'])!=set(SOURCES):raise core.PreviewError('Unknown check contract')
 for name in SOURCES:
  if core.digest(core.read(ROOT/name))!=value['sources'][name]:raise core.PreviewError('Check helper changed')
def source_files(value):
 folder=ROOT/'local-data/work-bundles'/value['attemptID'];raw=core.read(folder/'manifest.json',16384)
 if core.digest(raw)!=value['manifestHash']:raise core.PreviewError('Candidate manifest changed')
 manifest=json.loads(raw,object_pairs_hook=core.strict_object)
 if any(manifest.get(k)!=value[k] for k in ('projectID','taskID','scopeVersion')) or manifest.get('id')!=value['attemptID'] or manifest.get('version')!=1:raise core.PreviewError('Candidate task/project differs')
 files=value['files']
 if not isinstance(files,dict) or not 1<=len(files)<=8 or any(not valid_path(p) for p in files):raise core.PreviewError('Invalid candidate paths')
 result={}
 for path,digest in files.items():
  data=core.read(folder/'candidate'/path,24576)
  if manifest.get('files',{}).get('candidate/'+path)!=digest or core.digest(data)!=digest:raise core.PreviewError('Candidate bytes changed')
  result[path]=data
 if sum(map(len,result.values()))>49152:raise core.PreviewError('Candidate too large')
 return result
class Page(HTMLParser):
 def __init__(self):super().__init__(convert_charrefs=True);self.title=False;self.findings=[];self.links=[]
 def handle_starttag(self,tag,attrs):
  attrs=dict(attrs)
  if tag=='title':self.title=True
  if tag=='img' and 'alt' not in attrs:self.findings.append('Image has no alt attribute.')
  for key in ('src','href'):
   if attrs.get(key):self.links.append(attrs[key])
def review(files,plugin):
 findings=[]
 if plugin=='json-check':
  selected={p:b for p,b in files.items() if p.lower().endswith('.json')}
  if not selected:raise core.PreviewError('Select JSON source for this plugin')
  for path,data in selected.items():
   try:json.loads(data.decode('utf-8'),object_pairs_hook=core.strict_object,parse_constant=lambda value:(_ for _ in ()).throw(ValueError('Nonstandard JSON constant')))
   except (ValueError,core.PreviewError) as error:raise core.PreviewError(path+': '+str(error)[:256]) from None
  findings.append(f'Parsed {len(selected)} JSON files; no schema or application test.')
 else:
  selected={p:b for p,b in files.items() if p.lower().endswith(('.html','.htm'))}
  if not selected:raise core.PreviewError('Select HTML source for this plugin')
  for path,data in selected.items():
   page=Page();page.feed(data.decode('utf-8'));page.close()
   if not page.title:findings.append(path+': no title element.')
   findings.extend(path+': '+x for x in page.findings)
   for link in page.links:
    url=urlsplit(link)
    if url.scheme or url.netloc or not url.path:continue
    target=os.path.normpath(unquote(url.path).lstrip('/') if url.path.startswith('/') else str(Path(path).parent/unquote(url.path)))
    if target not in files:findings.append(path+': reference outside selected snapshot: '+link[:128])
  if not findings:findings.append('No title/alt/local-reference findings in the selected snapshot. Browser rendering, accessibility and behavior remain unchecked.')
 return findings[:40]
def execute(file,approved):
 file=file.resolve(strict=True);folder=file.parent;raw=core.read(file,131072)
 if core.digest(raw)!=approved:raise core.PreviewError('Reviewed check changed')
 value=json.loads(raw,object_pairs_hook=core.strict_object)
 keys={'version','id','projectID','attemptID','attemptRevision','taskID','scopeVersion','manifestHash','plugin','sources','files','deadlineNanoseconds','bootSessionID'}
 if not isinstance(value,dict) or set(value)!=keys or type(value['version']) is not int or value['version']!=1:raise core.PreviewError('Unsupported check request')
 for name in ('id','projectID','attemptID','taskID'):
  if str(uuid.UUID(value[name])).upper()!=value[name]:raise core.PreviewError('Invalid task/check identity')
 if folder!=ROOT/'local-data/work-checks'/value['id']:raise core.PreviewError('Unexpected check location')
 if any(type(value[k]) is not int or value[k]<1 for k in ('attemptRevision','scopeVersion')):raise core.PreviewError('Invalid task revision')
 if value['plugin'] not in ('swift-library','cpp-library','web-review','json-check'):raise core.PreviewError('Unsupported local plugin')
 check_sources(value);files=source_files(value)
 core.write(folder/'consumed',approved.encode())
 clock=load('work_build_clock',ROOT/'roundtable/live_service.py');end=clock.request_deadline(value,120)
 for path,data in files.items():
  target=folder/'input'/path
  # Only the bounded declared relative components; no recursive repository copy.
  current=folder
  for component in ('input',)+Path(path).parts[:-1]:
   current=current/component
   if not current.exists():core.mkdir(current)
  core.write(target,data)
 outputs=['input/'+p for p in files]
 if value['plugin'] in ('swift-library','cpp-library'):
  scratch=core.scratch_folder(value['id']);core.mkdir(scratch);core.mkdir(scratch/'tmp')
  for name in ('home','tmp','ModuleCache','SourcePreview.app','SourcePreview.app/Contents','SourcePreview.app/Contents/MacOS'):core.mkdir(folder/name)
  core.write(folder/'compiler-scratch.txt',str(scratch).encode());core.write(folder/'compile.sb',core.compiler_profile(folder,scratch))
  swift=value['plugin']=='swift-library';exts=('.swift',) if swift else ('.cpp','.cc','.cxx')
  selected_units=sorted((p for p in files if p.lower().endswith(exts)),key=lambda p:p.encode("utf-8"))
  units=[]
  if swift:
   core.mkdir(folder/'compile-units')
   for index,path in enumerate(selected_units):
    alias='compile-units/'+str(index)+'.swift';core.write(folder/alias,files[path]);outputs.append(alias);units.append(str(folder/alias))
  else:units=[str(folder/'input'/p) for p in selected_units]
  if not units:raise core.PreviewError('This snapshot has no compilation units for the selected plugin')
  binary=folder/'SourcePreview.app/Contents/MacOS/Candidate.dylib'
  args=[str(core.TOOLCHAIN/('swiftc' if swift else 'clang++'))]
  args+=['-emit-library','-parse-as-library','-module-cache-path',str(folder/'ModuleCache'),'-sdk',str(core.SDK),'-target','arm64-apple-macos14.0'] if swift else ['-dynamiclib','-std=c++17','-isysroot',str(core.SDK),'-target','arm64-apple-macos14.0','-I',str(folder/'input')]
  args+=units+['-o',str(binary)]
  core.write(folder/'invocation.json',core.encoded(args))
  env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin','HOME':str(folder/'home'),'TMPDIR':str(scratch/'tmp')+'/','SDKROOT':str(core.SDK),'DEVELOPER_DIR':str(core.DEVELOPER),'CLANG_MODULE_CACHE_PATH':str(folder/'ModuleCache'),'SWIFT_MODULECACHE_PATH':str(folder/'ModuleCache')}
  if not enough_space(folder,scratch,2*DISK_BUDGET+67108864):raise core.PreviewError('Not enough free disk headroom on workspace or temporary-storage volume for this bounded build')
  result=budget_supervise(['/usr/bin/sandbox-exec','-f',str(folder/'compile.sb')]+args,folder,scratch,env,end,clock.continuous_seconds)
  core.write(folder/'build.log',result.pop('output'));core.write(folder/'compile-result.json',core.encoded(result))
  if result['state']!='succeeded' or result['exitCode']!=0:raise core.PreviewError('Compiler failed or reached a bound. Retained logs, no launch.')
  outputs+=['build.log','compile-result.json','compile.sb','compiler-scratch.txt','invocation.json','SourcePreview.app/Contents/MacOS/Candidate.dylib']
 else:
  findings=review(files,value['plugin']);core.write(folder/'findings.json',core.encoded(findings));core.write(folder/'build.log','\n'.join(findings).encode()[:8192]);outputs+=['build.log','findings.json']
 check_sources(value)
 if source_files(value)!=files or any(core.read(folder/'input'/p,24576)!=data for p,data in files.items()):raise core.PreviewError('Check inputs changed')
 if clock.continuous_seconds()>=end:raise core.PreviewError('Check finished after deadline')
 receipt={k:value[k] for k in ('version','id','projectID','attemptID','attemptRevision','taskID','scopeVersion','manifestHash','plugin','sources')}
 receipt.update(files={p:core.digest(core.read(folder/p,67108864)) for p in outputs},executed=False,installed=False)
 core.write(folder/'receipt.json',core.encoded(receipt));return receipt
def main():
 parser=argparse.ArgumentParser();parser.add_argument('--request',type=Path,required=True);parser.add_argument('--approved-sha256',required=True);args=parser.parse_args()
 try:execute(args.request,args.approved_sha256);print('{"state":"completed","executed":false}');return 0
 except Exception as error:
  try:
   folder=args.request.resolve(strict=False).parent
   if folder.parent==ROOT/'local-data/work-checks' and re.fullmatch('[0-9A-F-]{36}',folder.name) and not (folder/'build.log').exists():core.write(folder/'build.log',str(error).encode()[:8192])
  except Exception:pass
  print('{"state":"failed","message":"Check stopped; inspect retained local diagnostics. No launch or retry."}');return 1
if __name__=='__main__':raise SystemExit(main())
