"""Build-only test host and exact managed-process attachment test; no app launch."""
from pathlib import Path
import argparse,json,os,uuid
parser=argparse.ArgumentParser();parser.add_argument('--work',type=Path,required=True);args=parser.parse_args()
b=args.work.resolve();assert b.parent==Path('/private/tmp') and b.name.startswith('beaniekit-preview-viewport-xcode-')
assert b.is_dir() and not any(b.iterdir()),'Expected new empty private test directory'
assert b.stat().st_uid==os.getuid() and b.stat().st_mode&0o077==0
(b/'fixture-owner.json').write_text(json.dumps(dict(purpose='BeanieKit fixed preview viewport tests',id=str(uuid.uuid4()))))
p=b/'NativeUI.xcodeproj';p.mkdir()
source=Path(__file__).with_name('SourcePreviewViewportTests.swift').read_text()
assert source.count('"__BEANIEKIT_RUNTIME_INFO__"')==1
(b/'NativeScreenTests.swift').write_text(source.replace('"__BEANIEKIT_RUNTIME_INFO__"',json.dumps(str(b/'runtime-info.json'))))
(b/'Placeholder.swift').write_text('import SwiftUI\n@main struct Placeholder:App {var body:some Scene {WindowGroup {Text("Build-only viewport test host")}}}\n')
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
common={'SDKROOT':'macosx','MACOSX_DEPLOYMENT_TARGET':'14.0','SWIFT_VERSION':'5.0','CODE_SIGN_IDENTITY':q('-'),'CODE_SIGN_STYLE':'Manual','ENABLE_USER_SCRIPT_SANDBOXING':'NO','GENERATE_INFOPLIST_FILE':'YES','ONLY_ACTIVE_ARCH':'YES'}
def config(settings):return add('XCBuildConfiguration',buildSettings={**common,**settings},name='Debug')
def configs(settings):return add('XCConfigurationList',buildConfigurations=[config(settings)],defaultConfigurationIsVisible='0',defaultConfigurationName='Debug')
bundle='local.beaniekit.preview-viewport-test-host'
ca=configs({'PRODUCT_NAME':q('UIAcceptance'),'PRODUCT_BUNDLE_IDENTIFIER':bundle})
ct=configs({'PRODUCT_NAME':q('NativeScreenTests'),'PRODUCT_BUNDLE_IDENTIFIER':'local.beaniekit.ui-acceptance.tests','TEST_TARGET_NAME':q('UIAcceptance')})
app=add('PBXNativeTarget',buildConfigurationList=ca,buildPhases=[sourcesApp],buildRules=[],dependencies=[],name='UIAcceptance',productName='UIAcceptance',productReference=productApp,productType=q('com.apple.product-type.application'))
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
(sh/'NativeScreens.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?><Scheme LastUpgradeVersion="2600" version="1.3"><BuildAction parallelizeBuildables="NO" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="YES">{ref(app,'UIAcceptance.app')}</BuildActionEntry><BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="YES">{ref(test,'NativeScreenTests.xctest')}</BuildActionEntry></BuildActionEntries></BuildAction><TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.PosixSpawn" shouldUseLaunchSchemeArgsEnv="NO"><Testables><TestableReference skipped="NO">{ref(test,'NativeScreenTests.xctest')}</TestableReference></Testables></TestAction></Scheme>''')
print(p)
