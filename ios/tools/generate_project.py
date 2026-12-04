"""Generate a dependency-free Xcode project from checked-in Swift sources."""
import hashlib
import json
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
objects={}
def ident(name):return hashlib.sha1(name.encode()).hexdigest()[:24].upper()
def add(name,body):
    i=ident(name);objects[i]=body;return i

def q(value):return json.dumps(value)
def array(values):return '('+','.join(values)+',)'

app_sources=sorted((ROOT/'ProntoCasino').glob('*.swift'))
test_sources=sorted((ROOT/'ProntoCasinoUITests').glob('*.swift'))
app_refs=[];app_builds=[];test_refs=[];test_builds=[]
for prefix,sources,refs,builds in [('app',app_sources,app_refs,app_builds),('tests',test_sources,test_refs,test_builds)]:
    for p in sources:
        ref=add(prefix+p.name, f'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {q(p.name)}; sourceTree = "<group>";')
        refs.append(ref)
        builds.append(add('build'+prefix+p.name,f'isa = PBXBuildFile; fileRef = {ref};'))
assets=add('assets','isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Assets.xcassets; sourceTree = "<group>";')
assetbuild=add('assetsbuild',f'isa = PBXBuildFile; fileRef = {assets};')
app_product=add('appproduct','isa = PBXFileReference; explicitFileType = wrapper.application; path = ProntoCasino.app; sourceTree = BUILT_PRODUCTS_DIR;')
test_product=add('testproduct','isa = PBXFileReference; explicitFileType = wrapper.cfbundle; path = ProntoCasinoUITests.xctest; sourceTree = BUILT_PRODUCTS_DIR;')
app_group=add('appgroup',f'isa = PBXGroup; children = {array(app_refs+[assets])}; path = ProntoCasino; sourceTree = "<group>";')
test_group=add('testgroup',f'isa = PBXGroup; children = {array(test_refs)}; path = ProntoCasinoUITests; sourceTree = "<group>";')
products=add('products',f'isa = PBXGroup; children = {array([app_product,test_product])}; name = Products; sourceTree = "<group>";')
root=add('root',f'isa = PBXGroup; children = {array([app_group,test_group,products])}; sourceTree = "<group>";')
def configs(name,settings):
    ids=[]
    for mode in ['Debug','Release']:
        extra='SWIFT_OPTIMIZATION_LEVEL = "-Onone"; DEBUG_INFORMATION_FORMAT = dwarf; ENABLE_TESTABILITY = YES;' if mode=='Debug' else 'SWIFT_OPTIMIZATION_LEVEL = "-O";'
        ids.append(add(name+mode,f'isa = XCBuildConfiguration; name = {mode}; buildSettings = {{ {settings} {extra} }};'))
    return add(name+'configs',f'isa = XCConfigurationList; buildConfigurations = {array(ids)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
project_config=configs('project','CLANG_ENABLE_MODULES = YES; SDKROOT = iphoneos; IPHONEOS_DEPLOYMENT_TARGET = 17.0; SWIFT_VERSION = 5.0;')
common='CODE_SIGN_STYLE = Automatic; GENERATE_INFOPLIST_FILE = YES; TARGETED_DEVICE_FAMILY = "1,2"; CURRENT_PROJECT_VERSION = 1; MARKETING_VERSION = 0.1.0;'
app_config=configs('app',common+''' ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon; PRODUCT_BUNDLE_IDENTIFIER = cl.prontocasino.demo; PRODUCT_NAME = "$(TARGET_NAME)";
INFOPLIST_KEY_CFBundleDisplayName = "Pronto Casino";
INFOPLIST_KEY_NSCameraUsageDescription = "Escanear el código QR de una comanda para retirarla en caja.";
INFOPLIST_KEY_NSLocalNetworkUsageDescription = "Conectar con el servidor de pruebas de Pronto Casino en tu red local.";
INFOPLIST_KEY_UILaunchScreen_Generation = YES;
INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES;
INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad = "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight";
INFOPLIST_KEY_UISupportedInterfaceOrientations = "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight";
''')
test_config=configs('test',common+' PRODUCT_BUNDLE_IDENTIFIER = cl.prontocasino.demo.uitests; PRODUCT_NAME = "$(TARGET_NAME)"; TEST_TARGET_NAME = ProntoCasino;')
def phase(name,kind,files):return add(name,f'isa = {kind}; buildActionMask = 2147483647; files = {array(files) if files else "()"}; runOnlyForDeploymentPostprocessing = 0;')
app_phases=[phase('appsources','PBXSourcesBuildPhase',app_builds),phase('appframeworks','PBXFrameworksBuildPhase',[]),phase('appresources','PBXResourcesBuildPhase',[assetbuild])]
test_phases=[phase('testsources','PBXSourcesBuildPhase',test_builds),phase('testframeworks','PBXFrameworksBuildPhase',[]),phase('testresources','PBXResourcesBuildPhase',[])]
app_target=add('apptarget',f'isa = PBXNativeTarget; buildConfigurationList = {app_config}; buildPhases = {array(app_phases)}; buildRules = (); dependencies = (); name = ProntoCasino; productName = ProntoCasino; productReference = {app_product}; productType = "com.apple.product-type.application";')
proxy=add('proxy',f'isa = PBXContainerItemProxy; containerPortal = {ident("project")}; proxyType = 1; remoteGlobalIDString = {app_target}; remoteInfo = ProntoCasino;')
dep=add('dependency',f'isa = PBXTargetDependency; target = {app_target}; targetProxy = {proxy};')
test_target=add('testtarget',f'isa = PBXNativeTarget; buildConfigurationList = {test_config}; buildPhases = {array(test_phases)}; buildRules = (); dependencies = {array([dep])}; name = ProntoCasinoUITests; productName = ProntoCasinoUITests; productReference = {test_product}; productType = "com.apple.product-type.bundle.ui-testing";')
project=add('project',f'isa = PBXProject; attributes = {{ LastUpgradeCheck = 1600; }}; buildConfigurationList = {project_config}; compatibilityVersion = "Xcode 14.0"; developmentRegion = es; hasScannedForEncodings = 0; knownRegions = (es,en,Base); mainGroup = {root}; productRefGroup = {products}; projectDirPath = ""; projectRoot = ""; targets = {array([app_target,test_target])};')
folder=ROOT/'ProntoCasino.xcodeproj';folder.mkdir(exist_ok=True)
(folder/'project.pbxproj').write_text('// !$*UTF8*$!\n{ archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n'+ '\n'.join(f'{i} = {{ {body} }};' for i,body in objects.items())+f'\n}}; rootObject = {project}; }}\n')
schemes=folder/'xcshareddata'/'xcschemes';schemes.mkdir(parents=True,exist_ok=True)
def ref(id,name,product):return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{id}" BuildableName="{product}" BlueprintName="{name}" ReferencedContainer="container:ProntoCasino.xcodeproj"/>'
appref=ref(app_target,'ProntoCasino','ProntoCasino.app');testref=ref(test_target,'ProntoCasinoUITests','ProntoCasinoUITests.xctest')
(schemes/'ProntoCasino.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.3">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{appref}</BuildActionEntry></BuildActionEntries></BuildAction>
<TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO">{testref}</TestableReference></Testables></TestAction>
<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{appref}</BuildableProductRunnable></LaunchAction>
<ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{appref}</BuildableProductRunnable></ProfileAction>
<AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>''')
