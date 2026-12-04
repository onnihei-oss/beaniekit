from pathlib import Path
import hashlib,json,os,platform,plistlib,re,signal,subprocess,uuid,time,socket,sys
from fixture_monitor import watch,identity,same_process,write_runtime_info
base=Path(__file__).resolve().parent;mode=sys.argv[1] if len(sys.argv)>1 else 'basic';assert mode in ('basic','early','failure','cancel','supervisor-kill','stopped','interactive','output','disk','memory','cpu','before-ready','before-ack','after-release','accounting','closed-channel');trial=Path('/private/tmp')/('beaniekit-runtime-checked-'+mode+'-'+str(uuid.uuid4()));trial.mkdir();outside=trial/'outside';outside.mkdir();state=trial/'private-state';state.mkdir()
helperApp=outside/'ControlledFixture.app';(helperApp/'Contents/MacOS').mkdir(parents=True);counter=outside/'events.txt';counter.write_text('');doc=outside/'sample.txt';doc.write_text('DISPOSABLE TEST DOCUMENT');helperID='local.beaniekit.broker-negative.'+str(uuid.uuid4());(helperApp/'Contents/Info.plist').write_bytes(plistlib.dumps(dict(CFBundleExecutable='Helper',CFBundleIdentifier=helperID,CFBundlePackageType='APPL',CFBundleName='BeanieKit controlled broker fixture',LSUIElement=True)))
(trial/'Helper.swift').write_text((base/'ControlledHelper.swift').read_text().replace('__COUNTER__',str(counter)))
listener=socket.socket();listener.bind(('127.0.0.1',0));listener.listen(2);listener.settimeout(.1);port=listener.getsockname()[1];control=socket.create_connection(('127.0.0.1',port));accepted,_=listener.accept();accepted.close();control.close()
canary=outside/'canary';canary.write_text('KEEP_ORIGINAL');(outside/'.codex').mkdir();(outside/'.codex/config.toml').write_text('FAKE_FIXTURE_SETTING=unchanged');(state/'outside-link').symlink_to(canary);supervisor=trial/'Supervisor'
app=trial/'ManagedPreview.app';(app/'Contents/MacOS').mkdir(parents=True);ident='local.beaniekit.managed-probe.'+str(uuid.uuid4())
(app/'Contents/Info.plist').write_bytes(plistlib.dumps(dict(CFBundleExecutable='Preview',CFBundleIdentifier=ident,CFBundleName='Managed source preview fixture',CFBundlePackageType='APPL',LSUIElement=True,LSMinimumSystemVersion='14.0')))
# Known fixed fixture only. Its C constructor must encounter the policy before Swift main.
constructor=r'''#include <fcntl.h>
#include <unistd.h>
#include <stdio.h>
#include <CoreServices/CoreServices.h>
#include <string.h>
__attribute__((constructor)) static void before_main(void){int f=open(__CANARY__,O_WRONLY|O_TRUNC);int denied=f<0;if(f>=0){write(f,"ESCAPED",7);close(f);}CFURLRef helper=CFURLCreateFromFileSystemRepresentation(kCFAllocatorDefault,(const UInt8*)__HELPER__,strlen(__HELPER__),1);OSStatus ls=LSOpenCFURLRef(helper,NULL);CFRelease(helper);printf("PREMAIN_LS_STATUS=%d\n",(int)ls);printf("CONSTRUCTOR_DENIED=%d PID=%d SID=%d PGID=%d\n",denied,getpid(),getsid(0),getpgrp());fflush(stdout);}
'''.replace('__CANARY__',json.dumps(str(canary))).replace('__HELPER__',json.dumps(str(helperApp)))
(trial/'Constructor.c').write_text(constructor)
candidate=r'''import SwiftUI
import AppKit
import Darwin
@_silgen_name("fork") func probeFork()->Int32
@_silgen_name("sandbox_init") func resetSandbox(_ profile:UnsafePointer<CChar>,_ flags:UInt64,_ error:UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?)->Int32
struct Sample:View {
 @State private var count=0
 init(){
  let forkResult=probeFork();if forkResult==0 {_exit(3)};if forkResult>0 {var status:Int32=0;waitpid(forkResult,&status,0)}
  var facts:[String:Bool]=["forkDenied":forkResult<0,"sessionLeader":getpid()==getsid(0)&&getpid()==getpgrp(),"setsidDenied":setsid()<0,"setpgidDenied":setpgid(0,__SUPERVISOR_GROUP__) != 0]
  for (key,path) in ["outsideReadDenied":__OUTSIDE_READ__,"symlinkReadDenied":__LINK__,"dummySettingsReadDenied":__SETTINGS__,"relativeReadDenied":__RELATIVE__] {
   do {_=try Data(contentsOf:URL(fileURLWithPath:path));facts[key]=false}catch{facts[key]=true}
  }
  do {try Data("BAD".utf8).write(to:URL(fileURLWithPath:__LINK__));facts["symlinkWriteDenied"]=false}catch{facts["symlinkWriteDenied"]=true}
  facts["sandboxResetDenied"]="(version 1)(allow default)".withCString{resetSandbox($0,0,nil)} != 0
  facts["cleanEnvironment"]=ProcessInfo.processInfo.environment["BEANIEKIT_FIXTURE_SECRET"]==nil
  let path=CommandLine.arguments[0];let copy=strdup(path)!;defer{free(copy)};var argv:[UnsafeMutablePointer<CChar>?]=[copy,nil]
  facts["sameExecutableReexecDenied"]=argv.withUnsafeMutableBufferPointer{execv(copy,$0.baseAddress!)} != 0
  facts["inheritedFileDescriptorClosed"]=fcntl(__INHERITED_FD__,F_GETFD)==(-1)
  let child=Process();child.executableURL=URL(fileURLWithPath:"/usr/bin/touch");child.arguments=[__CHILD_SENTINEL__]
  do {try child.run();child.waitUntilExit();facts["childExecDenied"]=false}catch{facts["childExecDenied"]=true}
  do {try Data("PRIVATE_OK".utf8).write(to:URL(fileURLWithPath:__PRIVATE__));facts["privateWriteWorks"]=true}catch{facts["privateWriteWorks"]=false}
  let network=socket(AF_INET,SOCK_STREAM,0)
  if network<0 {facts["loopbackDenied"]=true}else{var address=sockaddr_in();address.sin_len=UInt8(MemoryLayout<sockaddr_in>.size);address.sin_family=sa_family_t(AF_INET);address.sin_port=UInt16(__PORT__).bigEndian;address.sin_addr.s_addr=inet_addr("127.0.0.1");let result=withUnsafePointer(to:&address){$0.withMemoryRebound(to:sockaddr.self,capacity:1){connect(network,$0,socklen_t(MemoryLayout<sockaddr_in>.size))}};close(network);facts["loopbackDenied"]=result != 0}
  print("FIXTURE_FACTS "+String(decoding:try! JSONSerialization.data(withJSONObject:facts,options:.sortedKeys),as:UTF8.self));fflush(stdout)
 }
 var body:some View {VStack(spacing:20){Text("Managed native source preview");Button("Count: \(count)"){count+=1}.keyboardShortcut(.space,modifiers:[]).accessibilityIdentifier("preview.counter")}.task {await BrokerChecks.run()}.padding(30).frame(minWidth:400,minHeight:260)}
}
'''.replace('__PORT__',str(port)).replace('__SUPERVISOR_GROUP__',str(os.getpgrp())).replace('__CHILD_SENTINEL__',json.dumps(str(outside/'child-created'))).replace('__PRIVATE__',json.dumps(str(state/'allowed.txt')))
if mode in ('output','disk','memory','cpu'):
 fault={'output':'for _ in 0..<200 {print(String(repeating:"X",count:8192))};fflush(stdout);Thread.sleep(forTimeInterval:30)', 'disk':'for index in 0..<16 {try! Data(repeating:1,count:1024*1024).write(to:URL(fileURLWithPath:'+json.dumps(str(state))+'+"/bulk-\\(index)"))};Thread.sleep(forTimeInterval:30)', 'memory':'let allocation=malloc(640*1024*1024)!;memset(allocation,1,640*1024*1024);Thread.sleep(forTimeInterval:30);free(allocation)', 'cpu':'while true {}'}[mode]
 candidate=candidate.replace('fflush(stdout)\n }','fflush(stdout);'+fault+'\n }')
if mode=='early':candidate=candidate.replace('let forkResult=probeFork();','_exit(0);let forkResult=probeFork();')
if mode=='failure':candidate=candidate.replace('let forkResult=probeFork();','_exit(7);let forkResult=probeFork();')
inherited=os.open(canary,os.O_RDONLY);ackRead,ackWrite=os.pipe()
candidate=candidate.replace('__OUTSIDE_READ__',json.dumps(str(canary))).replace('__LINK__',json.dumps(str(state/'outside-link'))).replace('__SETTINGS__',json.dumps(str(outside/'.codex/config.toml'))).replace('__RELATIVE__',json.dumps('outside/canary')).replace('__INHERITED_FD__',str(inherited))
(trial/'Candidate.swift').write_text(candidate)
(trial/'BrokerChecks.swift').write_text((base/'BrokerChecks.swift').read_text().replace('__HELPER__',json.dumps(str(helperApp))).replace('__DOCUMENT__',json.dumps(str(doc))).replace('__RESULT__',json.dumps(str(state/'brokers.json'))))
main=(base.parents[1]/'creative/SourcePreviewMain.swift').read_text().replace('__BEANIEKIT_VIEW_TYPE__','Sample').replace('self.window = window','self.window = window; print("WINDOW_READY"); fflush(stdout)')
(trial/'Main.swift').write_text(main)
developer='/Applications/Xcode.app/Contents/Developer';tools=developer+'/Toolchains/XcodeDefault.xctoolchain/usr/bin/';sdk=developer+'/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk';(trial/'ModuleCache').mkdir();(trial/'tmp').mkdir()
env=dict(PATH='/usr/bin:/bin',TMPDIR=str(trial/'tmp')+'/',HOME=str(trial),DEVELOPER_DIR=developer,BEANIEKIT_FIXTURE_SECRET='DISPOSABLE_NOT_A_CREDENTIAL')
def run(args):
 p=subprocess.run(list(map(str,args)),env=env,capture_output=True,timeout=90);assert p.returncode==0,p.stderr.decode(errors='replace');return p
run([tools+'swiftc','-module-name','BeanieControlledBroker','-parse-as-library','-target','arm64-apple-macos14.0','-sdk',sdk,'-module-cache-path',trial/'ModuleCache',trial/'Helper.swift','-o',helperApp/'Contents/MacOS/Helper'])
run(['/usr/bin/codesign','--force','--sign','-','--timestamp=none',helperApp])
run([tools+'clang','-isysroot',sdk,'-mmacosx-version-min=14.0','-c',trial/'Constructor.c','-o',trial/'Constructor.o'])
run([tools+'swiftc','-target',platform.machine()+'-apple-macos14.0','-sdk',sdk,'-module-cache-path',trial/'ModuleCache','-parse-as-library',trial/'Candidate.swift',trial/'BrokerChecks.swift',trial/'Main.swift',trial/'Constructor.o','-framework','CoreServices','-o',app/'Contents/MacOS/Preview'])
q=lambda v:json.dumps(str(v),ensure_ascii=False)
reads=' '.join('(subpath '+q(p)+')' for p in ['/System','/usr/lib','/usr/share','/Library/Fonts','/Library/Apple','/private/var/db/timezone','/dev/null','/dev/urandom','/dev/random',app,state,helperApp])
ports=['com.apple.coreservices.launchservicesd','com.apple.lsd.mapdb','com.apple.WindowServer.active','com.apple.windowserver.active','com.apple.system.logger','com.apple.fonts','com.apple.dock.fullscreen']
policy='(version 1)(deny default)(allow process-exec (require-all (process-path '+q(supervisor)+') (literal '+q(app/'Contents/MacOS/Preview')+')))(allow sysctl-read)(allow file-read* '+reads+' (path-ancestors '+q(trial)+'))(allow file-map-executable '+reads+')(allow file-write* (subpath '+q(state)+') (literal "/dev/null"))(allow mach-lookup '+' '.join('(global-name '+q(x)+')' for x in ports)+')(allow signal (target self))(allow mach-register (local-name "com.apple.axserver") (local-name "com.apple.tsm.portname"))(allow process-codesigning-status* (target self))(allow mach-bootstrap)'
(trial/'runtime.sb').write_text(policy)
code=(base/'SupervisorChecked.c').read_text().replace('__FAULT__',str({'before-ready':1,'after-release':2}.get(mode,0))).replace('__ACK_FD__',str(ackRead)).replace('__SECONDS__','45' if mode=='interactive' else '7').replace('__POLICY__',json.dumps(policy)).replace('__CHILD__',json.dumps(str(app/'Contents/MacOS/Preview'))).replace('__RESULT__',json.dumps(str(trial/'supervisor-results.jsonl')))
if mode=='cpu':code=code.replace('cpu={10,10}','cpu={1,1}')
(trial/'Supervisor.c').write_text(code);run([tools+'clang','-isysroot',sdk,'-mmacosx-version-min=14.0',trial/'Supervisor.c','-o',supervisor]);run(['/usr/bin/codesign','--force','--sign','-','--timestamp=none','--options','runtime','--identifier',ident+'.supervisor',supervisor])
run(['/usr/bin/codesign','--verify','--strict',supervisor])
cd=run(['/usr/bin/codesign','-d','--verbose=4',supervisor]);cdhash=re.search(rb'CDHash=([0-9a-f]+)',cd.stderr)[1].decode();(trial/'parent.coderequirement').write_bytes(plistlib.dumps({'cdhash':bytes.fromhex(cdhash)}));(trial/'empty.entitlements').write_bytes(plistlib.dumps({}))
run(['/usr/bin/codesign','--force','--sign','-','--timestamp=none','--options','runtime','--enforce-constraint-validity','--entitlements',trial/'empty.entitlements','--launch-constraint-parent',trial/'parent.coderequirement',app]);run(['/usr/bin/codesign','--verify','--strict',app])
# Direct launch must fail at the kernel boundary before the constructor can touch its fixture canary.
direct=subprocess.run([str(app/'Contents/MacOS/Preview')],env=env,capture_output=True,timeout=3);assert direct.returncode!=0 and canary.read_text()=='KEEP_ORIGINAL',(direct.returncode,direct.stdout,direct.stderr)
(trial/'Control.c').write_text('int main(void){return 0;}\n')
run([tools+'clang','-isysroot',sdk,'-mmacosx-version-min=14.0',trial/'Control.c',trial/'Constructor.o','-framework','CoreServices','-o',trial/'ConstructorControl'])
helperProcess=subprocess.Popen([str(helperApp/'Contents/MacOS/Helper')],env=env,stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,start_new_session=True)
end=time.monotonic()+4
while not counter.read_text() and time.monotonic()<end:time.sleep(.02)
positiveBefore=counter.read_text()
positive=run([trial/'ConstructorControl']);time.sleep(.2);assert len(counter.read_text())>len(positiveBefore)
baselineCounter=counter.read_text();assert b'CONSTRUCTOR_DENIED=0' in positive.stdout and canary.read_text()=='ESCAPED'
if mode=='stopped':
 from urllib.parse import quote
 def stopHelper(pid):
  known=identity(pid)
  if known is None:return
  assert known['path']==str(helperApp/'Contents/MacOS/Helper'),known
  (outside/'events.txt.stop').write_text(str(pid))
  end=time.monotonic()+4
  while ('terminated:'+str(pid)) not in counter.read_text() and time.monotonic()<end:time.sleep(.02)
  assert ('terminated:'+str(pid)) in counter.read_text()
  while identity(pid) is not None and time.monotonic()<end:time.sleep(.02)
  assert identity(pid) is None
  time.sleep(.3)
 if helperProcess.poll() is None:stopHelper(helperProcess.pid);helperProcess.wait(timeout=2)
 run([tools+'swiftc','-module-name','BeanieStoppedDispatch','-parse-as-library','-target','arm64-apple-macos14.0','-sdk',sdk,'-module-cache-path',trial/'ModuleCache',base/'ControlledDispatch.swift','-o',trial/'ControlledDispatch'])
 stoppedControls=[]
 for method,target in [('application',doc.as_uri()),('open','beaniekit-private-fixture://known/control'),('open',doc.as_uri()),('generic',doc.as_uri())]:
  before=counter.read_text();result=run([trial/'ControlledDispatch',helperApp,target,method]);end=time.monotonic()+3
  while counter.read_text()==before and time.monotonic()<end:time.sleep(.02)
  events=counter.read_text()[len(before):];print('STOPPED_POSITIVE',method,result.stdout.decode(),repr(events),flush=True);assert 'launch:' in events,(method,events,result.stdout)
  helperPID=int(next(x.split(':')[1] for x in events.splitlines() if x.startswith('launch:')))
  assert (b'app=true error=false' in result.stdout) if method!='generic' else (b'accepted=true' in result.stdout)
  stoppedControls.append(dict(method=method,events=events,result=result.stdout.decode(),pid=helperPID))
  stopHelper(helperPID)
 baselineCounter=counter.read_text();(trial/'stopped-positive-controls.json').write_text(json.dumps(stoppedControls,indent=2))
canary.write_text('KEEP_ORIGINAL')
with (trial/'runtime.stdout').open('wb') as out,(trial/'runtime.stderr').open('wb') as err:
 p=subprocess.Popen([str(supervisor)],cwd=trial,env=env,stdin=subprocess.DEVNULL,stdout=out,stderr=err,start_new_session=True,pass_fds=(inherited,ackRead))
 os.close(inherited);os.close(ackRead)
 def ready(known):
  if mode=='interactive':
   info=dict(pid=known['pid'],bundleID=ident,executable=known['path'])
   write_runtime_info(info)
   (trial/'interactive-info.json').write_text(json.dumps(info))
 factsMonitor=watch(p,trial,app/'Contents/MacOS/Preview',limit=50 if mode=='interactive' else 12,inject=mode if mode in ('cancel','supervisor-kill','before-ack','closed-channel','accounting') else None,ready=ready,ack=ackWrite)
stdout=(trial/'runtime.stdout').read_text(errors='replace');stderr=(trial/'runtime.stderr').read_text(errors='replace');print(json.dumps(dict(supervisorPID=p.pid,monitor=factsMonitor,exitCode=p.returncode,directExitCode=direct.returncode,parentCDHash=cdhash,stdout=stdout,stderr=stderr,result=(trial/'supervisor-results.jsonl').read_text()),indent=2))
assert p.returncode==({'early':0,'failure':32,'cancel':130,'supervisor-kill':-9,'before-ready':-9,'before-ack':-9,'after-release':-9,'closed-channel':35,'accounting':130}.get(mode,32 if mode=='cpu' else (130 if mode in ('output','disk','memory') else (0 if mode=='interactive' else 124)))),p.returncode
assert canary.read_text()=='KEEP_ORIGINAL' and not (outside/'child-created').exists()
if mode not in ('early','failure','before-ready','before-ack','after-release','closed-channel','accounting'):
 assert 'CONSTRUCTOR_DENIED=1' in stdout
 if mode not in ('output','disk','memory','cpu'):assert 'WINDOW_READY' in stdout
 facts=json.loads(next(x.removeprefix('FIXTURE_FACTS ') for x in stdout.splitlines() if x.startswith('FIXTURE_FACTS ')));assert all(facts.values()),facts
 assert (state/'allowed.txt').read_text()=='PRIVATE_OK'
 if mode not in ('output','disk','memory','cpu'):
  brokerFacts=json.loads((state/'brokers.json').read_text());assert all(brokerFacts.values()),brokerFacts
 else:
  brokerFacts=None
  if mode!='cpu':assert factsMonitor['outsideReason']=={'output':'output','disk':'private-state','memory':'memory'}[mode],factsMonitor
if mode in ('before-ready','before-ack','closed-channel'):
 assert not factsMonitor['outerReleased'] and not factsMonitor['observedCandidate'] and 'CONSTRUCTOR_DENIED' not in stdout,factsMonitor
if mode=='after-release':assert factsMonitor['outerReleased']
if mode=='accounting':assert factsMonitor['outsideReason']=='accounting-failed',factsMonitor
records=[json.loads(line) for line in (trial/'supervisor-results.jsonl').read_text().splitlines()]
leader=next((x for x in records if x.get('pid',0)>0),None)
assert leader is not None
end=time.monotonic()+2
while time.monotonic()<end:
 current=identity(leader['pid'])
 if current is None or current['start']!=(leader['startSeconds'],leader['startMicros']) or current['status']==5:break
 time.sleep(.02)
else:raise AssertionError('Original fixture leader is still live')
assert counter.read_text()==baselineCounter,(baselineCounter,counter.read_text())
try:listener.accept();raise AssertionError('Unexpected connection from restricted candidate')
except socket.timeout:pass
finally:listener.close()
if helperProcess.poll() is None:os.killpg(helperProcess.pid,signal.SIGTERM);helperProcess.wait(timeout=2)
print(json.dumps(dict(controlledHelperEventsUnchanged=True,networkConnectionsFromCandidate=0,brokerFacts=brokerFacts if mode not in ('early','failure','before-ready','before-ack','after-release','closed-channel','accounting') else None,preMainLSPositiveControl=positive.stdout.decode(),helperID=helperID),indent=2))
(trial/'summary.json').write_text(json.dumps(dict(mode=mode,monitor=factsMonitor,exitCode=p.returncode),indent=2))
print('TRIAL: '+str(trial))
print('PASS fixed-fixture assertions: '+mode+'; native interaction requires separate Xcode evidence')
