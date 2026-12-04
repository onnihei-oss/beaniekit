"""Developer-only fixed fixtures. No owner/model source input or provider calls.

The positive native control is deliberately unrestricted and contains only the
fixed counter. It is never a fallback for the restricted native test.
"""
from pathlib import Path
import argparse,json,os,subprocess,sys,tempfile,time
BASE=Path(__file__).resolve().parent
MODES=['basic','stopped','early','failure','cancel','supervisor-kill','before-ready','before-ack','after-release','closed-channel','accounting','output','disk','memory','cpu']
parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('mode',choices=MODES+['all','native-positive','native-restricted']);args=parser.parse_args()
ENV=dict(os.environ,DEVELOPER_DIR='/Applications/Xcode.app/Contents/Developer',PYTHONDONTWRITEBYTECODE='1',PYTHONNOUSERSITE='1')
XCODE='/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild'
if args.mode in MODES or args.mode=='all':
    work=Path(tempfile.mkdtemp(prefix='beaniekit-runtime-regressions-',dir='/private/tmp'))
    print(work,flush=True);results=[]
    for mode in MODES if args.mode=='all' else [args.mode]:
        with (work/(mode+'.log')).open('xb') as log:
            result=subprocess.run([sys.executable,'-B',str(BASE/'probe_checked.py'),mode],env=ENV,stdout=log,stderr=subprocess.STDOUT,timeout=100)
        results.append(dict(mode=mode,exit=result.returncode));print(json.dumps(results[-1]),flush=True)
        if result.returncode:break
    (work/'summary.json').write_text(json.dumps(results,indent=2))
    raise SystemExit(0 if all(item['exit']==0 for item in results) else 1)
work=Path(tempfile.mkdtemp(prefix='beaniekit-preview-viewport-xcode-',dir='/private/tmp'));print(work,flush=True)
subprocess.run([sys.executable,'-B',str(BASE.parent/'NativeUI/make_preview_viewport_project.py'),'--work',str(work)],env=ENV,check=True)
common=[XCODE,'-project',str(work/'NativeUI.xcodeproj'),'-scheme','NativeScreens','-destination','platform=macOS,arch=arm64','-derivedDataPath',str(work/'DerivedData')]
with (work/'build.log').open('xb') as log:
    subprocess.run(common+['build-for-testing','-quiet'],env=ENV,stdout=log,stderr=subprocess.STDOUT,check=True,timeout=120)
fixture='probe_gui_control.py' if args.mode=='native-positive' else 'probe_gui_narrow.py'
env=dict(ENV,BEANIEKIT_RUNTIME_XCODE_WORK=str(work))
with (work/'fixture.log').open('xb') as fixtureLog:
    process=subprocess.Popen([sys.executable,'-B',str(BASE/fixture),'interactive'],env=env,stdout=fixtureLog,stderr=subprocess.STDOUT)
    try:
        end=time.monotonic()+25
        while not (work/'runtime-info.json').exists():
            if process.poll() is not None:raise RuntimeError('Fixture failed before managed identity; inspect fixture.log')
            if time.monotonic()>=end:raise RuntimeError('No fresh managed identity')
            time.sleep(.03)
        with (work/'native.log').open('xb') as nativeLog:
            result=subprocess.run(common+['test-without-building','-only-testing:NativeScreenTests/SourcePreviewViewportTests/testTrustedHarnessCounterResizeAndClose','-resultBundlePath',str(work/'Viewport.xcresult'),'-parallel-testing-enabled','NO'],env=ENV,stdout=nativeLog,stderr=subprocess.STDOUT,timeout=105)
    finally:
        # Its independent native 45-second deadline remains active on Xcode failure.
        process.wait(timeout=55)
summary=dict(mode=args.mode,xcodeExit=result.returncode,fixtureExit=process.returncode,work=str(work))
(work/'summary.json').write_text(json.dumps(summary,indent=2));print(json.dumps(summary),flush=True)
raise SystemExit(0 if result.returncode==0 and process.returncode==0 else 1)
