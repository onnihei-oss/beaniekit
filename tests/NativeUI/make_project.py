from pathlib import Path
import json,shutil,argparse,shlex
from xml.sax.saxutils import escape
parser=argparse.ArgumentParser();parser.add_argument('--repo',type=Path,required=True);parser.add_argument('--work',type=Path,required=True)
parser.add_argument('--approve-small-local-planning-trial', action='store_true', help='Explicitly authorize the separate single real local trial test; never used by the default fixture suite')
parser.add_argument('--local-history-fixture', action='store_true', help='Use the separate in-memory local-reply fixture executable and save/reopen test')
parser.add_argument('--approve-codex-auto-team-trial', action='store_true', help='Separate owner-authorized four-call Codex-only Auto team trial; never a fixture/default test')
parser.add_argument('--mixed-trial-claude', help='Exact existing Claude executable, only for the explicit mixed trial/test generation')
parser.add_argument('--approve-mixed-auto-team-trial', action='store_true', help='Separate owner-authorized Codex/Claude/installed-local Auto team trial; never default')
parser.add_argument('--auto-team-fixture', action='store_true', help='Use the separate in-memory team fixture executable; never a real provider')
parser.add_argument('--guardian-lab-fixture', action='store_true', help='Separate generated-sample Guardian acceptance tests; blocks all model calls')
parser.add_argument('--guardian-restore-fixture', action='store_true', help='Sample copied-plan restore verification; original path unavailable, no providers')
parser.add_argument('--guardian-copy-fixture', action='store_true', help='Approved saved-plan copy/verification with generated sample targets; no real providers')
parser.add_argument('--archive-plans-fixture', action='store_true', help='Read-only saved archive plan tests with generated source/destination trees')
parser.add_argument('--guardian-failure-fixture', action='store_true', help='Full bounded sample batch and faults after real partial writes; no providers')
parser.add_argument('--creative-fixture', action='store_true', help='Separate creative UI/Butler fixture, no real models or accounts')
parser.add_argument('--ui-worker-fixture', action='store_true', help='Isolated implementation worker, fixed response, real local compilation')
parser.add_argument('--approve-ui-worker-trial', action='store_true', help='Separate owner-authorized one-call Codex UI implementation trial')
parser.add_argument('--ui-worker-preview', type=Path, help='Read-only launch of one compiled worker candidate; no models')
parser.add_argument('--guardian-batch-candidate', type=Path, help='Test the app in an extracted disposable distribution')
parser.add_argument('--guardian-batch-fixture', type=Path, help='Disposable fixture staged by the caller in /private/tmp')
parser.add_argument('--guardian-batch-native', action='store_true', help='Use macOS Trash in the isolated fixture account')
args=parser.parse_args()
if args.guardian_batch_native and not args.guardian_batch_candidate:
 parser.error('--guardian-batch-native requires --guardian-batch-candidate')
if sum([args.guardian_batch_candidate is not None,args.ui_worker_preview is not None,args.ui_worker_fixture,args.approve_ui_worker_trial,args.creative_fixture,args.guardian_failure_fixture,args.guardian_restore_fixture,args.guardian_copy_fixture,args.archive_plans_fixture,args.guardian_lab_fixture,args.local_history_fixture,args.auto_team_fixture,args.approve_small_local_planning_trial,args.approve_codex_auto_team_trial,args.approve_mixed_auto_team_trial])>1: raise SystemExit('Fixture and real-generation modes are mutually exclusive')
if args.mixed_trial_claude and not args.approve_mixed_auto_team_trial: raise SystemExit('Mixed executable scope needs explicit mixed trial')
repo=args.repo.resolve();b=args.work.resolve();b.mkdir(parents=True,exist_ok=True);p=b/'NativeUI.xcodeproj';p.mkdir(exist_ok=True)
test_source=Path(__file__).with_name('GuardianBatchScreenTests.swift' if args.guardian_batch_candidate else 'UIWorkerPreviewTests.swift' if args.ui_worker_preview else 'UIWorkerScreenTests.swift' if (args.ui_worker_fixture or args.approve_ui_worker_trial) else 'CreativeScreenTests.swift' if args.creative_fixture else 'GuardianFailureScreenTests.swift' if args.guardian_failure_fixture else 'GuardianRestoreScreenTests.swift' if args.guardian_restore_fixture else 'GuardianCopyScreenTests.swift' if args.guardian_copy_fixture else 'ArchivePlanScreenTests.swift' if args.archive_plans_fixture else 'GuardianLabScreenTests.swift' if args.guardian_lab_fixture else 'ApprovedMixedAutoTeam.swift' if args.approve_mixed_auto_team_trial else 'ApprovedCodexAutoTeam.swift' if args.approve_codex_auto_team_trial else 'AutoTeamScreenTests.swift' if args.auto_team_fixture else 'LocalHistorySaveTests.swift' if args.local_history_fixture else 'ApprovedLocalTrial.swift' if args.approve_small_local_planning_trial else 'NativeScreenTests.swift').read_text()
fixture=b/'xcode fixture workspace'
(b/'NativeScreenTests.swift').write_text(test_source.replace('"__UI_WORKER_CANDIDATE__"',json.dumps(str(args.ui_worker_preview.resolve()) if args.ui_worker_preview else '',ensure_ascii=False)).replace('"__BEANIEKIT_UI_FIXTURE_ROOT__"',json.dumps(str(fixture),ensure_ascii=False)).replace('"__BEANIEKIT_GUARDIAN_INTERRUPTION_ROOT__"',json.dumps(str(b/'guardian interruption fixture workspace'),ensure_ascii=False)).replace('"__GUARDIAN_PLAN_SAMPLES__"',json.dumps(str(b/'Archive plan sample data'),ensure_ascii=False)))
if args.guardian_batch_candidate:
 candidate=args.guardian_batch_candidate.resolve(strict=True)
 (b/'NativeScreenTests.swift').write_text(test_source.replace('"__GUARDIAN_CANDIDATE__"',json.dumps(str(candidate),ensure_ascii=False)).replace('__GUARDIAN_NATIVE_FIXTURE__ == 1', str(args.guardian_batch_native).lower()).replace('"__GUARDIAN_FIXTURE__"',json.dumps(str(args.guardian_batch_fixture.resolve(strict=True)) if args.guardian_batch_fixture else '',ensure_ascii=False)))
if not fixture.exists() and not args.guardian_batch_candidate:

 for entry in json.loads((repo/'PACKAGE_MANIFEST.json').read_text())['entries']:
  # The creative fixture needs current code/resources, not copies of every
  # historical test screenshot/recording. Keep original evidence in the repo.
  if args.creative_fixture and Path(entry['path']).parts[0]=='qa':continue
  src=repo/entry['path'];dst=fixture/entry['path'];dst.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(src,dst)
 shutil.copy2(repo/'PACKAGE_MANIFEST.json',fixture/'PACKAGE_MANIFEST.json')
if args.creative_fixture:
 # Current additive worker assets are explicit even before the next source manifest is packaged.
 for name in ['creative/work_build.py','skills/multi-file-implementation/SKILL.md','skills/build-evidence-review/SKILL.md']:
  src=repo/name;dst=fixture/name;dst.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(src,dst)
 multi=b/'multi-file sample project';multi.mkdir(exist_ok=False)
 (multi/'First.swift').write_text('func first() -> Int {1}\n')
 (multi/'Second.swift').write_text('func second() -> Int {1}\n')
 sources=b/'source context samples';sources.mkdir(exist_ok=False)
 (sources/'chosen.swift').write_bytes('PRIVATE_UNSELECTED_LINE\r\nlet headline = "Good ideas start here."\r\n// Keep approval controls reachable — café\r\nPRIVATE_TAIL\r\n'.encode('utf-8'))
 (sources/'reference.md').write_text('A local reference\nUse source labels and line ranges.\nNo model calls.\n')
 (sources/'patch.swift').write_bytes('import SwiftUI\r\nstruct Sample: View {\r\n    var body: some View { Text("Good ideas") }\r\n}\r\n'.encode('utf-8'))
if args.guardian_lab_fixture:
 worker=fixture/'guardian/fixture_archive.py';worker.parent.mkdir(parents=True,exist_ok=True)
 source=(repo/'guardian/fixture_archive.py').read_text()
 # Test-only controllable delay inside this disposable workspace, never production source.
 if source.count("        if phase=='copy':")!=1:raise SystemExit("Cannot safely install sample-only copy delay")
 source=source.replace("        if phase=='copy':", "        if phase=='copy':\n            if (Path(root)/'ui-copy-delay').exists():\n                import time; time.sleep(20)")
 worker.write_text(source)
if args.archive_plans_fixture:
 from archive_plan_fixtures import create, instrument
 create(b/'Archive plan sample data')
 module=fixture/'guardian/archive_plan.py';module.parent.mkdir(parents=True,exist_ok=True)
 module.write_text(instrument((repo/'guardian/archive_plan.py').read_text()))
if args.guardian_copy_fixture:
 from guardian_copy_fixtures import stage
 stage(b/'Archive plan sample data',fixture,repo)
if args.guardian_restore_fixture:
 from guardian_restore_fixtures import stage
 stage(b/'Archive plan sample data',fixture,repo)
if args.guardian_failure_fixture:
 from guardian_failure_fixtures import stage
 stage(b/'Archive plan sample data',fixture,repo)
if not args.guardian_batch_candidate:
 # A second guard makes it impossible for this fixture workspace to run discovered live CLIs.
 helper=fixture/'roundtable/live_service.py'
 helper_source=(repo/'roundtable/live_service.py').read_text()
 needle='result=execute(json.loads(raw),file.parent)'
 replacement='data=json.loads(raw)\n        if any(data.get(p) != "/usr/bin/false" for p in ("claude","codex")):\n            raise LiveError("LOCAL UI FIXTURE refuses all executables except /usr/bin/false")\n        if data.get("question", "").startswith("LOCAL_UI_CANCEL_FIXTURE:"): time.sleep(30)\n        result=execute(data,file.parent)'
 if helper_source.count(needle)!=1:raise SystemExit('Cannot safely install fixture-only provider guard')
 helper.write_text(helper_source.replace(needle,replacement))
 # Team turns are blocked in every ordinary fixture workspace. The separate live
 # test admits only the exact authorized question/models and one four-turn run.
 team_helper=fixture/'roundtable/team_turn.py'
 team_source=(repo/'roundtable/team_turn.py').read_text()
 team_needle='value=execute(json.loads(raw),file.parent)'
 if team_source.count(team_needle)!=1:raise SystemExit('Cannot safely install team test boundary')
 if args.approve_codex_auto_team_trial:
  from codex_trial_scope import SOURCE as trial_scope
  team_source=team_source.replace('def main():',trial_scope+'\n\ndef main():',1)
  team_replacement='request=json.loads(raw)\n        authorize_codex_trial(request,file.parent)\n        value=execute(request,file.parent)'
 elif args.approve_mixed_auto_team_trial:
  from mixed_trial_scope import source as mixed_scope
  home=Path.home()
  candidates=[home/'.local/bin/claude',Path('/opt/homebrew/bin/claude'),Path('/usr/local/bin/claude')]
  extensions=home/'.vscode/extensions'
  if extensions.is_dir():
   candidates += [entry/'resources/native-binary/claude' for entry in sorted(extensions.iterdir(),key=lambda p:p.name,reverse=True) if entry.name.startswith('anthropic.claude-code-') and entry.name.endswith('darwin-arm64')]
  import os
  claude=args.mixed_trial_claude or next((str(p) for p in candidates if p.is_file() and os.access(p,os.X_OK)),None)
  if claude is not None and (not Path(claude).is_absolute() or not Path(claude).is_file() or not os.access(claude,os.X_OK)):raise SystemExit('Existing executable required')
  if claude is None:raise SystemExit('Existing Claude CLI required for approved mixed trial')
  team_source=team_source.replace('def main():',mixed_scope(claude)+'\n\ndef main():',1)
  team_replacement='request=json.loads(raw)\n        authorize_mixed_trial(request,file.parent)\n        value=execute(request,file.parent)'
 else:
  team_replacement='raise live.LiveError("LOCAL UI FIXTURE refuses real team turns")'
 team_helper.write_text(team_source.replace(team_needle,team_replacement))
if args.guardian_lab_fixture:
 # Xcode's sandboxed runner stays read-only. The parent stages the delayed-copy fixture.
 interruption=b/'guardian interruption fixture workspace'
 if interruption.exists():raise SystemExit('Refusing to replace an existing interruption workspace')
 shutil.copytree(fixture,interruption)
 (interruption/'ui-copy-delay').write_text('Test-only copy delay; generated sample workspace.\n')

# The test app is the production binary, copied into an isolated local test bundle.
# Xcode's tiny placeholder supplies app-target packaging; the final build phase replaces it.
(b/'Placeholder.swift').write_text('import SwiftUI\n@main struct Placeholder: App { var body: some Scene { WindowGroup { Text("Packaging placeholder") } } }\n')
q=lambda x:json.dumps(str(x),ensure_ascii=False)
obj={};i=1
def add(isa,**fields):
 global i
 key=f'{i:024X}';i+=1;obj[key]=dict(isa=isa,**fields);return key
def raw(x):return x
fileApp=add('PBXFileReference',lastKnownFileType='sourcecode.swift',path=q('Placeholder.swift'),sourceTree='"<group>"')
fileTest=add('PBXFileReference',lastKnownFileType='sourcecode.swift',path=q('NativeScreenTests.swift'),sourceTree='"<group>"')
productApp=add('PBXFileReference',explicitFileType='wrapper.application',path='UIAcceptance.app',sourceTree='BUILT_PRODUCTS_DIR')
productTest=add('PBXFileReference',explicitFileType='wrapper.cfbundle',path='NativeScreenTests.xctest',sourceTree='BUILT_PRODUCTS_DIR')
buildApp=add('PBXBuildFile',fileRef=fileApp);buildTest=add('PBXBuildFile',fileRef=fileTest)
sourcesApp=add('PBXSourcesBuildPhase',buildActionMask='2147483647',files=[buildApp],runOnlyForDeploymentPostprocessing='0')
sourcesTest=add('PBXSourcesBuildPhase',buildActionMask='2147483647',files=[buildTest],runOnlyForDeploymentPostprocessing='0')
binary=repo/('.build/ui-worker-fixture/BeanieKit' if (args.ui_worker_fixture or args.approve_ui_worker_trial) else '.build/creative-fixture/BeanieKit' if args.creative_fixture else '.build/guardian-candidate/debug/BeanieKit' if (args.guardian_failure_fixture or args.guardian_lab_fixture or args.archive_plans_fixture or args.guardian_copy_fixture or args.guardian_restore_fixture) else '.build/auto-team-fixture/BeanieKit' if args.auto_team_fixture else '.build/local-history-fixture/BeanieKit' if args.local_history_fixture else '.build/debug/BeanieKit')
if args.ui_worker_preview:
 candidate=args.ui_worker_preview.resolve()
 # Only verified fixed files from the supplied generated candidate are copied.
 import hashlib
 receipt=json.loads((candidate/'build-receipt.json').read_text())
 expected={'UIWorkerPreview.app/Contents/MacOS/UIWorkerPreview','UIWorkerPreview.app/Contents/Info.plist','UIWorkerPreview.app/Contents/Resources/Butler.png'}
 version=receipt.get('version')
 if type(version) is not int or version not in (1,2,3,4,5,6):raise SystemExit('Unsupported preview renderer version')
 if version>=2:expected|={'UIWorkerPreview.app/Contents/Resources/'+name for name in ['ButlerThinking-v2.png','ButlerWave-v2.png','ButlerGreeting-v3.png']}
 if version in (3,4,5,6):expected.add('UIWorkerPreview.app/Contents/Resources/ButlerGreeting-v4.png')
 if set(receipt['files'])!=expected:raise SystemExit('Unexpected preview files')
 for name,digest in receipt['files'].items():
  file=candidate/name
  if file.is_symlink() or file.resolve()!=file or not file.is_file() or file.stat().st_nlink!=1 or file.stat().st_size>16777216 or hashlib.sha256(file.read_bytes()).hexdigest()!=digest:raise SystemExit('Changed preview file')
 binary=candidate/'UIWorkerPreview.app/Contents/MacOS/UIWorkerPreview'
script='set -e\ncp '+shlex.quote(str(binary))+' "$TARGET_BUILD_DIR/$EXECUTABLE_PATH"\n'
if args.ui_worker_preview:
 script+='mkdir -p "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"\n'
 for name in sorted(expected):
  if name.startswith('UIWorkerPreview.app/Contents/Resources/'):
   script+='cp '+shlex.quote(str(candidate/name))+' "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/'+Path(name).name+'"\n'


resource=repo/('.build/ui-worker-candidate/debug/BeanieKit_BeanieKit.bundle' if (args.ui_worker_fixture or args.approve_ui_worker_trial) else '.build/creative-candidate/debug/BeanieKit_BeanieKit.bundle' if args.creative_fixture else '.build/guardian-candidate/debug/BeanieKit_BeanieKit.bundle' if (args.guardian_failure_fixture or args.guardian_lab_fixture or args.archive_plans_fixture or args.guardian_copy_fixture or args.guardian_restore_fixture) else '.build/auto-team-candidate/debug/BeanieKit_BeanieKit.bundle' if args.auto_team_fixture else '.build/debug/BeanieKit_BeanieKit.bundle')
script += 'if [ -d '+shlex.quote(str(resource))+' ]; then mkdir -p "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"; ditto '+shlex.quote(str(resource))+' "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/BeanieKit_BeanieKit.bundle"; fi\n'
shell=add('PBXShellScriptBuildPhase',buildActionMask='2147483647',files=[],inputPaths=[],outputPaths=[],runOnlyForDeploymentPostprocessing='0',shellPath='/bin/sh',shellScript=q(script),alwaysOutOfDate='1')
common={'SDKROOT':'macosx','MACOSX_DEPLOYMENT_TARGET':'14.0','SWIFT_VERSION':'5.0','CODE_SIGN_IDENTITY':q('-'),'CODE_SIGN_STYLE':'Manual','ENABLE_USER_SCRIPT_SANDBOXING':'NO','GENERATE_INFOPLIST_FILE':'YES','ONLY_ACTIVE_ARCH':'YES'}
def config(settings):return add('XCBuildConfiguration',buildSettings={**common,**settings},name='Debug')
def configs(settings):return add('XCConfigurationList',buildConfigurations=[config(settings)],defaultConfigurationIsVisible='0',defaultConfigurationName='Debug')
bundle='local.beaniekit.ui-worker-preview-acceptance' if args.ui_worker_preview else 'local.beaniekit.ui-worker-acceptance' if (args.ui_worker_fixture or args.approve_ui_worker_trial) else 'local.beaniekit.creative-acceptance' if args.creative_fixture else 'local.beaniekit.guardian-failure-acceptance' if args.guardian_failure_fixture else 'local.beaniekit.guardian-restore-acceptance' if args.guardian_restore_fixture else 'local.beaniekit.guardian-copy-acceptance' if args.guardian_copy_fixture else 'local.beaniekit.guardian-plan-acceptance' if args.archive_plans_fixture else 'local.beaniekit.guardian-acceptance' if args.guardian_lab_fixture else 'local.beaniekit.ui-acceptance'
ca=configs({'PRODUCT_NAME':q('UIAcceptance'),'PRODUCT_BUNDLE_IDENTIFIER':bundle})
ct=configs({'PRODUCT_NAME':q('NativeScreenTests'),'PRODUCT_BUNDLE_IDENTIFIER':'local.beaniekit.ui-acceptance.tests','TEST_TARGET_NAME':q('UIAcceptance')})
app=add('PBXNativeTarget',buildConfigurationList=ca,buildPhases=[sourcesApp,shell],buildRules=[],dependencies=[],name='UIAcceptance',productName='UIAcceptance',productReference=productApp,productType=q('com.apple.product-type.application'))
proxy=add('PBXContainerItemProxy',containerPortal='PROJECT_PLACEHOLDER',proxyType='1',remoteGlobalIDString=app,remoteInfo='UIAcceptance')
dep=add('PBXTargetDependency',target=app,targetProxy=proxy)
test=add('PBXNativeTarget',buildConfigurationList=ct,buildPhases=[sourcesTest],buildRules=[],dependencies=[dep],name='NativeScreenTests',productName='NativeScreenTests',productReference=productTest,productType=q('com.apple.product-type.bundle.ui-testing'))
gproducts=add('PBXGroup',children=[productApp,productTest],name='Products',sourceTree='"<group>"')
groot=add('PBXGroup',children=[fileApp,fileTest,gproducts],sourceTree='"<group>"')
project=add('PBXProject',attributes={'LastUpgradeCheck':'2600','TargetAttributes':{test:{'TestTargetID':app}}},buildConfigurationList=configs({}),compatibilityVersion=q('Xcode 14.0'),developmentRegion='en',knownRegions=['en','Base'],mainGroup=groot,productRefGroup=gproducts,projectDirPath=q(''),projectRoot=q(''),targets=[app,test])
obj[proxy]['containerPortal']=project
# OpenStep serializer: all scalar values are already quoted where necessary.
def enc(x):
 if isinstance(x,dict):return '{ '+ ' '.join(k+' = '+enc(v)+';' for k,v in x.items())+' }'
 if isinstance(x,list):return '( '+', '.join(enc(v) for v in x)+(' ,' if x else '')+' )'
 return x
(p/'project.pbxproj').write_text('// !$*UTF8*$!\n'+enc(dict(archiveVersion='1',classes={},objectVersion='56',objects=obj,rootObject=project)))
sh=p/'xcshareddata/xcschemes';sh.mkdir(parents=True,exist_ok=True)
ref=lambda target,name:f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="{name}" BlueprintName="{name.split(".")[0]}" ReferencedContainer="container:NativeUI.xcodeproj"/>'
(sh/'NativeScreens.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?><Scheme LastUpgradeVersion="2600" version="1.3"><BuildAction parallelizeBuildables="NO" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="YES">{ref(app,'UIAcceptance.app')}</BuildActionEntry><BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="YES">{ref(test,'NativeScreenTests.xctest')}</BuildActionEntry></BuildActionEntries></BuildAction><TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.PosixSpawn" shouldUseLaunchSchemeArgsEnv="NO"><Testables><TestableReference skipped="NO">{ref(test,'NativeScreenTests.xctest')}</TestableReference></Testables><EnvironmentVariables><EnvironmentVariable key="BEANIEKIT_UI_FIXTURE_ROOT" value="{escape(str(fixture))}" isEnabled="YES"/></EnvironmentVariables></TestAction></Scheme>''')
print(p)
