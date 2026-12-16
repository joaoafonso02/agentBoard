# Regenerates AgentBoard.xcodeproj. Usage: python3 genproj.py [TEAM_ID]
import sys, os, hashlib
root = os.path.dirname(os.path.abspath(__file__))
team = sys.argv[1] if len(sys.argv) > 1 else ""
def i(name): return hashlib.md5(name.encode()).hexdigest()[:24].upper()

files = {
 'Shared/Board.swift': ['app'],
 'Shared/Look.swift': ['app'],
 'AgentBoard/AgentBoardApp.swift': ['app'],
 'AgentBoard/AgentModel.swift': ['app'],
 'AgentBoard/AgentDetail.swift': ['app'],
 'AgentBoard/Conversation.swift': ['app'],
 'AgentBoard/MarkdownTable.swift': ['app'],
 'AgentBoard/Composer.swift': ['app'],
 'AgentBoard/ComposerTextView.swift': ['app'],
 'AgentBoard/Panel.swift': ['app'],
 'AgentBoard/Settings.swift': ['app'],
 'AgentBoard/NewAgent.swift': ['app'],
 'AgentBoard/Notifier.swift': ['app'],
 'AgentBoard/ModInstaller.swift': ['app'],
 'AgentBoard/Tickets.swift': ['app'],
 'AgentBoard/Sidebar.swift': ['app'],
}
other = ['AgentBoard/Info.plist', 'AgentBoard/AgentBoard.entitlements']
o=[]
o.append('// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 56;\n\tobjects = {\n')
for f,ts in files.items():
    for t in ts:
        o.append(f'\t\t{i("bf"+t+f)} = {{isa = PBXBuildFile; fileRef = {i("fr"+f)}; }};\n')
o.append(f'\t\t{i("embedbf")} = {{isa = PBXBuildFile; fileRef = {i("prod.ext")}; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};\n')
o.append(f'\t\t{i("proxy")} = {{isa = PBXContainerItemProxy; containerPortal = {i("project")}; proxyType = 1; remoteGlobalIDString = {i("target.ext")}; remoteInfo = AgentBoardWidget; }};\n')
o.append(f'\t\t{i("embedphase")} = {{isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; dstSubfolderSpec = 13; files = ({i("embedbf")}, ); name = "Embed Foundation Extensions"; runOnlyForDeploymentPostprocessing = 0; }};\n')
for f in list(files)+other:
    base=os.path.basename(f)
    ft = 'sourcecode.swift' if f.endswith('.swift') else ('text.plist.entitlements' if f.endswith('.entitlements') else 'text.plist.xml')
    o.append(f'\t\t{i("fr"+f)} = {{isa = PBXFileReference; lastKnownFileType = {ft}; path = "{base}"; sourceTree = "<group>"; }};\n')
o.append(f'\t\t{i("prod.app")} = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = AgentBoard.app; sourceTree = BUILT_PRODUCTS_DIR; }};\n')
o.append(f'\t\t{i("prod.ext")} = {{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = AgentBoardWidget.appex; sourceTree = BUILT_PRODUCTS_DIR; }};\n')
for t in ['app','ext']:
    o.append(f'\t\t{i("fw"+t)} = {{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0; }};\n')
groups = {'Shared':[], 'AgentBoard':[]}
for f in list(files)+other: groups[f.split('/')[0]].append(f)
for g,fs in groups.items():
    ch=', '.join(i("fr"+f) for f in fs)
    o.append(f'\t\t{i("grp"+g)} = {{isa = PBXGroup; children = ({ch}, ); path = {g}; sourceTree = "<group>"; }};\n')
o.append(f'\t\t{i("grpProducts")} = {{isa = PBXGroup; children = ({i("prod.app")}, ); name = Products; sourceTree = "<group>"; }};\n')
o.append(f'\t\t{i("grpMain")} = {{isa = PBXGroup; children = ({i("grpShared")}, {i("grpAgentBoard")}, {i("grpProducts")}, ); sourceTree = "<group>"; }};\n')
o.append(f'\t\t{i("target.app")} = {{isa = PBXNativeTarget; buildConfigurationList = {i("cfl.app")}; buildPhases = ({i("src.app")}, {i("fwapp")}, ); buildRules = (); dependencies = (); name = AgentBoard; productName = AgentBoard; productReference = {i("prod.app")}; productType = "com.apple.product-type.application"; }};\n')
o.append(f'\t\t{i("target.ext")} = {{isa = PBXNativeTarget; buildConfigurationList = {i("cfl.ext")}; buildPhases = ({i("src.ext")}, {i("fwext")}, ); buildRules = (); dependencies = (); name = AgentBoardWidget; productName = AgentBoardWidget; productReference = {i("prod.ext")}; productType = "com.apple.product-type.app-extension"; }};\n')
o.append(f'\t\t{i("project")} = {{isa = PBXProject; attributes = {{BuildIndependentTargetsInParallel = 1; LastSwiftUpdateCheck = 1540; LastUpgradeCheck = 1540; }}; buildConfigurationList = {i("cfl.proj")}; compatibilityVersion = "Xcode 14.0"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, Base, ); mainGroup = {i("grpMain")}; productRefGroup = {i("grpProducts")}; projectDirPath = ""; projectRoot = ""; targets = ({i("target.app")}, ); }};\n')
for t in ['app']:
    ch=', '.join(i("bf"+t+f) for f,ts in files.items() if t in ts)
    o.append(f'\t\t{i("src."+t)} = {{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({ch}, ); runOnlyForDeploymentPostprocessing = 0; }};\n')
o.append(f'\t\t{i("dep")} = {{isa = PBXTargetDependency; target = {i("target.ext")}; targetProxy = {i("proxy")}; }};\n')
sign = (f'CODE_SIGN_STYLE = Automatic; DEVELOPMENT_TEAM = {team}; CODE_SIGN_IDENTITY = "Apple Development";' if team
        else 'CODE_SIGN_STYLE = Manual; CODE_SIGN_IDENTITY = "-"; DEVELOPMENT_TEAM = "";')
proj = 'ALWAYS_SEARCH_USER_PATHS = NO; MACOSX_DEPLOYMENT_TARGET = 14.0; SDKROOT = macosx; SWIFT_VERSION = 5.0; ENABLE_USER_SCRIPT_SANDBOXING = YES;'
for c in ['Debug','Release']:
    extra = 'DEBUG_INFORMATION_FORMAT = dwarf; ONLY_ACTIVE_ARCH = YES; SWIFT_OPTIMIZATION_LEVEL = "-Onone"; SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;' if c=='Debug' else 'SWIFT_COMPILATION_MODE = wholemodule;'
    o.append(f'\t\t{i("cfg.proj."+c)} = {{isa = XCBuildConfiguration; buildSettings = {{{proj} {extra}}}; name = {c}; }};\n')
    o.append(f'\t\t{i("cfg.app."+c)} = {{isa = XCBuildConfiguration; buildSettings = {{PRODUCT_NAME = AgentBoard; PRODUCT_BUNDLE_IDENTIFIER = dev.joao.agentboard; GENERATE_INFOPLIST_FILE = YES; INFOPLIST_FILE = AgentBoard/Info.plist; INFOPLIST_KEY_LSUIElement = YES; INFOPLIST_KEY_CFBundleDisplayName = "Agent Board"; MARKETING_VERSION = 1.0; CURRENT_PROJECT_VERSION = 1; CODE_SIGN_ENTITLEMENTS = AgentBoard/AgentBoard.entitlements; ENABLE_HARDENED_RUNTIME = YES; COMBINE_HIDPI_IMAGES = YES; LD_RUNPATH_SEARCH_PATHS = ("$(inherited)", "@executable_path/../Frameworks"); {sign} }}; name = {c}; }};\n')
    o.append(f'\t\t{i("cfg.ext."+c)} = {{isa = XCBuildConfiguration; buildSettings = {{PRODUCT_NAME = AgentBoardWidget; PRODUCT_BUNDLE_IDENTIFIER = dev.joao.agentboard.widget; GENERATE_INFOPLIST_FILE = YES; INFOPLIST_FILE = AgentBoardWidget/Info.plist; INFOPLIST_KEY_CFBundleDisplayName = "Agent Board"; MARKETING_VERSION = 1.0; CURRENT_PROJECT_VERSION = 1; CODE_SIGN_ENTITLEMENTS = AgentBoardWidget/AgentBoardWidget.entitlements; ENABLE_HARDENED_RUNTIME = YES; SKIP_INSTALL = YES; LD_RUNPATH_SEARCH_PATHS = ("$(inherited)", "@executable_path/../Frameworks", "@executable_path/../../../../Frameworks"); {sign} }}; name = {c}; }};\n')
for k in ['proj','app']:
    o.append(f'\t\t{i("cfl."+k)} = {{isa = XCConfigurationList; buildConfigurations = ({i("cfg."+k+".Debug")}, {i("cfg."+k+".Release")}, ); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; }};\n')
o.append(f'\t}};\n\trootObject = {i("project")};\n}}\n')
d=os.path.join(root,'AgentBoard.xcodeproj'); os.makedirs(d,exist_ok=True)
open(os.path.join(d,'project.pbxproj'),'w').write(''.join(o))
print('written', d, 'team=', team or '(ad-hoc)')
