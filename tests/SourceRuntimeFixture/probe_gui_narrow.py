from pathlib import Path
import hashlib,json,os,platform,plistlib,re,signal,subprocess,uuid,time,socket,sys
from fixture_monitor import watch,identity,same_process,write_runtime_info
base=Path(__file__).resolve().parent;mode=sys.argv[1] if len(sys.argv)>1 else 'basic';assert mode in ('basic','early','failure','cancel','supervisor-kill','stopped','interactive','output','disk','memory','cpu','before-ready','before-ack','after-release','accounting','closed-channel');trial=Path('/private/tmp')/('beaniekit-runtime-ui-narrow-'+mode+'-'+str(uuid.uuid4()));trial.mkdir();outside=trial/'outside';outside.mkdir();state=trial/'private-state';state.mkdir()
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
constructor='#include <stdio.h>\n__attribute__((constructor)) static void before_main(void){puts("CONTROL_INITIALIZER");fflush(stdout);}'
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
candidate='import SwiftUI\nstruct Sample:View {@State private var count=0;var body:some View {VStack(spacing:20){Text("Managed native source preview");Button("Count: \\(count)"){count+=1}.keyboardShortcut(.space,modifiers:[]).accessibilityIdentifier("preview.counter")}.padding(30).frame(minWidth:400,minHeight:260)}}'
(trial/'Candidate.swift').write_text(candidate)
(trial/'BrokerChecks.swift').write_text((base/'BrokerChecks.swift').read_text().replace('__HELPER__',json.dumps(str(helperApp))).replace('__DOCUMENT__',json.dumps(str(doc))).replace('__RESULT__',json.dumps(str(state/'brokers.json'))))
main=(base.parents[1]/'creative/SourcePreviewMain.swift').read_text().replace('__BEANIEKIT_VIEW_TYPE__','Sample')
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

# This positive control executes only the fixed counter above. Never arbitrary/model source.
with (trial/'runtime.stdout').open('wb') as out,(trial/'runtime.stderr').open('wb') as err:
 p=subprocess.Popen([str(supervisor)],cwd=trial,env=env,stdin=subprocess.DEVNULL,stdout=out,stderr=err,start_new_session=True,pass_fds=(inherited,ackRead))
 os.close(inherited);os.close(ackRead)
 def ready(known):
  info=dict(pid=known['pid'],bundleID=ident,executable=known['path'])
  write_runtime_info(info)
 factsMonitor=watch(p,trial,app/'Contents/MacOS/Preview',limit=50,ready=ready,ack=ackWrite)
summary=dict(fixedCounterStrictControl=True,trial=str(trial),exitCode=p.returncode,monitor=factsMonitor,stdout=(trial/'runtime.stdout').read_text(),stderr=(trial/'runtime.stderr').read_text(),result=(trial/'supervisor-results.jsonl').read_text())
print(json.dumps(summary,indent=2));(trial/'summary.json').write_text(json.dumps(summary,indent=2))
assert p.returncode==0 and factsMonitor['outerReleased'] and factsMonitor['observedCandidate']
print('PASS fixed counter strict-profile UI control; broader containment requires separate negative evidence')
