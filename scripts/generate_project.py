#!/usr/bin/env python3
"""Generate the local Xcode project deterministically, with no third-party generator."""
from pathlib import Path
import hashlib
import os

ROOT = Path(__file__).resolve().parent.parent
# Forks sign with their own team: `NOVA_TEAM_ID=ABCDE12345 NOVA_BUNDLE_ID=com.example.nova make project`.
TEAM_ID = os.environ.get('NOVA_TEAM_ID') or 'VZ4UFMNM67'
BUNDLE_ID = os.environ.get('NOVA_BUNDLE_ID') or 'com.limoncreatif.nova'
APP_GROUP = TEAM_ID + '.' + BUNDLE_ID
objects = {}
def ident(name): return hashlib.sha256(name.encode()).hexdigest()[:24].upper()
def q(value): return '"' + str(value).replace('\\', '\\\\').replace('"', '\\"') + '"'
def add(name, value):
    key = ident(name); objects[key] = value; return key
def array(values): return '(' + ', '.join(values) + ',)'

files = sorted(p for p in ROOT.glob('Sources/**/*.swift') if not {'NovaSaver', 'NovaWidgets', 'NovaWidgetCenter'} & set(p.parts))
# WidgetKit calls from the app go through this one-file static library, which imports WidgetKit non-publicly:
# importing WidgetKit into the app module itself leaks SwiftUI overloads that break long modifier chains.
center_files = sorted(ROOT.glob('Sources/NovaWidgetCenter/*.swift'))
# The macOS screen saver, embedded so Settings can install it; it runs in Apple's sandboxed saver host.
saver_files = sorted(ROOT.glob('Sources/NovaSaver/*.swift'))
# The WidgetKit extension: its own sources plus the Foundation-only NovaCore files it shares with the app.
widget_files = sorted(ROOT.glob('Sources/NovaWidgets/**/*.swift')) + [ROOT / 'Sources/NovaCore/WidgetSnapshot.swift', ROOT / 'Sources/NovaCore/WidgetSnapshotHome.swift', ROOT / 'Sources/NovaCore/WidgetCommand.swift', ROOT / 'Sources/NovaCore/WidgetBarSteps.swift', ROOT / 'Sources/NovaCore/PlaceName.swift']
refs, builds, widget_builds, center_builds, saver_builds = [], [], [], [], []
for path in sorted(set(files) | set(widget_files) | set(center_files) | set(saver_files)):
    relative = path.relative_to(ROOT).as_posix()
    ref = add('ref:' + relative, '{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = ' + q(relative) + '; sourceTree = SOURCE_ROOT;}')
    refs.append(ref)
    if path in files:
        builds.append(add('build:' + relative, '{isa = PBXBuildFile; fileRef = ' + ref + ';}'))
    if path in widget_files:
        widget_builds.append(add('widget-build:' + relative, '{isa = PBXBuildFile; fileRef = ' + ref + ';}'))
    if path in center_files:
        center_builds.append(add('center-build:' + relative, '{isa = PBXBuildFile; fileRef = ' + ref + ';}'))
    if path in saver_files:
        saver_builds.append(add('saver-build:' + relative, '{isa = PBXBuildFile; fileRef = ' + ref + ';}'))
catalog = 'Resources/Localizable.xcstrings'
ref = add(catalog, '{isa = PBXFileReference; lastKnownFileType = text.json.xcstrings; path = ' + q(catalog) + '; sourceTree = SOURCE_ROOT;}')
refs.append(ref)
resources = [add('catalog-build', '{isa = PBXBuildFile; fileRef = ' + ref + ';}')]
# The extension bundles the same catalog, so widget labels follow Nova's language.
widget_resources = [add('widget-catalog-build', '{isa = PBXBuildFile; fileRef = ' + ref + ';}')]
for relative in ('Resources/NovaWidgets-Info.plist', 'Resources/NovaWidgets.entitlements'):
    refs.append(add('ref:' + relative, '{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = ' + q(relative) + '; sourceTree = SOURCE_ROOT;}'))
for path in sorted(ROOT.glob('Resources/AgentHooks/*.json')) + sorted(ROOT.glob('Resources/Wallpapers/*.png')) + [ROOT / 'scripts/nova_agent_hook.py']:
    relative = path.relative_to(ROOT).as_posix()
    kind = 'text.json' if path.suffix == '.json' else 'image.png' if path.suffix == '.png' else 'text.script.python'
    ref = add('ref:' + relative, '{isa = PBXFileReference; lastKnownFileType = ' + kind + '; path = ' + q(relative) + '; sourceTree = SOURCE_ROOT;}')
    refs.append(ref)
    resources.append(add('resource:' + relative, '{isa = PBXBuildFile; fileRef = ' + ref + ';}'))
assets = ROOT / 'Resources/Assets.xcassets'
if assets.exists():
    ref = add('ref:Resources/Assets.xcassets', '{isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = ' + q('Resources/Assets.xcassets') + '; sourceTree = SOURCE_ROOT;}')
    refs.append(ref)
    resources.append(add('resource:Resources/Assets.xcassets', '{isa = PBXBuildFile; fileRef = ' + ref + ';}'))
product = add('product', '{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = Nova.app; sourceTree = BUILT_PRODUCTS_DIR;}')
widget_product = add('widget-product', '{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = NovaWidgets.appex; sourceTree = BUILT_PRODUCTS_DIR;}')
center_product = add('center-product', '{isa = PBXFileReference; explicitFileType = archive.ar; includeInIndex = 0; path = libNovaWidgetCenter.a; sourceTree = BUILT_PRODUCTS_DIR;}')
saver_product = add('saver-product', '{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = NovaSaver.saver; sourceTree = BUILT_PRODUCTS_DIR;}')
product_group = add('products', '{isa = PBXGroup; name = Products; children = ' + array([product, widget_product, center_product, saver_product]) + '; sourceTree = "<group>";}')
main = add('main', '{isa = PBXGroup; children = ' + array(refs + [product_group]) + '; sourceTree = "<group>";}')
source_phase = add('sources', '{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ' + array(builds) + '; runOnlyForDeploymentPostprocessing = 0;}')
resource_phase = add('resources', '{isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ' + array(resources) + '; runOnlyForDeploymentPostprocessing = 0;}')
center_link = add('center-link', '{isa = PBXBuildFile; fileRef = ' + center_product + ';}')
framework_phase = add('frameworks', '{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = ' + array([center_link]) + '; runOnlyForDeploymentPostprocessing = 0;}')
center_source_phase = add('center-sources', '{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ' + array(center_builds) + '; runOnlyForDeploymentPostprocessing = 0;}')
widget_source_phase = add('widget-sources', '{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ' + array(widget_builds) + '; runOnlyForDeploymentPostprocessing = 0;}')
widget_resource_phase = add('widget-resources', '{isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ' + array(widget_resources) + '; runOnlyForDeploymentPostprocessing = 0;}')
widget_framework_phase = add('widget-frameworks', '{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;}')
embed_file = add('embed-widgets-build', '{isa = PBXBuildFile; fileRef = ' + widget_product + '; settings = {ATTRIBUTES = (RemoveHeadersOnCopy, ); };}')
# dstSubfolderSpec 13 = PlugIns: Nova.app/Contents/PlugIns/NovaWidgets.appex.
embed_phase = add('embed-widgets', '{isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; dstSubfolderSpec = 13; files = ' + array([embed_file]) + '; name = "Embed App Extensions"; runOnlyForDeploymentPostprocessing = 0;}')
saver_source_phase = add('saver-sources', '{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ' + array(saver_builds) + '; runOnlyForDeploymentPostprocessing = 0;}')
embed_saver_file = add('embed-saver-build', '{isa = PBXBuildFile; fileRef = ' + saver_product + '; settings = {ATTRIBUTES = (CodeSignOnCopy, RemoveHeadersOnCopy, ); };}')
# dstSubfolderSpec 1 = wrapper: Nova.app/Contents/Library/Screen Savers/NovaSaver.saver (code stays out of Resources).
embed_saver_phase = add('embed-saver', '{isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = "Contents/Library/Screen Savers"; dstSubfolderSpec = 1; files = ' + array([embed_saver_file]) + '; name = "Embed Screen Saver"; runOnlyForDeploymentPostprocessing = 0;}')
config_ids = []
for config in ('Debug', 'Release'):
    settings = {
        'PRODUCT_NAME': 'Nova', 'PRODUCT_BUNDLE_IDENTIFIER': BUNDLE_ID, 'NOVA_APP_GROUP': APP_GROUP,
        'MACOSX_DEPLOYMENT_TARGET': '15.0', 'SDKROOT': 'macosx', 'SUPPORTED_PLATFORMS': 'macosx', 'ALWAYS_SEARCH_USER_PATHS': 'NO',
        'ARCHS': 'arm64', 'SWIFT_VERSION': '6.0', 'SWIFT_STRICT_CONCURRENCY': 'complete',
        'GENERATE_INFOPLIST_FILE': 'YES', 'INFOPLIST_KEY_CFBundleDisplayName': 'Nova',
        'ASSETCATALOG_COMPILER_APPICON_NAME': 'AppIcon',
        'INFOPLIST_KEY_NSHumanReadableCopyright': 'Nova',
        'INFOPLIST_KEY_NSAppleEventsUsageDescription': 'Nova uses the apps you connect to show selected music and notes.',
        'INFOPLIST_KEY_NSLocationWhenInUseUsageDescription': 'Nova uses your location only when you choose it, to find local prayer times.',
        'INFOPLIST_KEY_NSLocationUsageDescription': 'Nova uses your location only when you choose it, to find local prayer times.',
        # Keys Xcode has no INFOPLIST_KEY_ setting for; merged into the generated Info.plist.
        'INFOPLIST_FILE': 'Resources/Info-Additions.plist',
        'INFOPLIST_KEY_LSApplicationCategoryType': 'public.app-category.productivity',
        'MARKETING_VERSION': '1.0.1', 'CURRENT_PROJECT_VERSION': '24',
        'CODE_SIGN_STYLE': 'Automatic', 'CODE_SIGN_IDENTITY': '-', 'CODE_SIGN_ENTITLEMENTS': 'Resources/Nova.entitlements', 'ENABLE_HARDENED_RUNTIME': 'YES',
        'ENABLE_APP_SANDBOX': 'NO', 'SWIFT_EMIT_LOC_STRINGS': 'YES',
        'SWIFT_OPTIMIZATION_LEVEL': '-Onone' if config == 'Debug' else '-O',
        'DEBUG_INFORMATION_FORMAT': 'dwarf' if config == 'Debug' else 'dwarf-with-dsym',
        'SWIFT_ACTIVE_COMPILATION_CONDITIONS': 'DEBUG' if config == 'Debug' else '',
    }
    config_ids.append(add(config, '{isa = XCBuildConfiguration; buildSettings = {' + ''.join(k + ' = ' + q(v) + ';' for k, v in settings.items()) + '}; name = ' + config + ';}'))
configs = add('config-list', '{isa = XCConfigurationList; buildConfigurations = ' + array(config_ids) + '; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;}')
widget_config_ids, project_config_ids, center_config_ids, saver_config_ids = [], [], [], []
for config in ('Debug', 'Release'):
    # Sandboxed, as WidgetKit requires; reads the snapshot the app writes into the App Group container.
    settings = {
        'PRODUCT_NAME': 'NovaWidgets', 'PRODUCT_BUNDLE_IDENTIFIER': BUNDLE_ID + '.widgets', 'NOVA_APP_GROUP': APP_GROUP,
        'MACOSX_DEPLOYMENT_TARGET': '15.0', 'SDKROOT': 'macosx', 'SUPPORTED_PLATFORMS': 'macosx', 'ALWAYS_SEARCH_USER_PATHS': 'NO',
        'ARCHS': 'arm64', 'SWIFT_VERSION': '6.0', 'SWIFT_STRICT_CONCURRENCY': 'complete',
        'GENERATE_INFOPLIST_FILE': 'YES', 'INFOPLIST_FILE': 'Resources/NovaWidgets-Info.plist',
        'INFOPLIST_KEY_CFBundleDisplayName': 'Nova', 'INFOPLIST_KEY_NSHumanReadableCopyright': 'Nova',
        # Must match the containing app's versions.
        'MARKETING_VERSION': '1.0.1', 'CURRENT_PROJECT_VERSION': '24',
        'CODE_SIGN_STYLE': 'Automatic', 'CODE_SIGN_IDENTITY': '-', 'CODE_SIGN_ENTITLEMENTS': 'Resources/NovaWidgets.entitlements',
        'ENABLE_HARDENED_RUNTIME': 'YES', 'ENABLE_APP_SANDBOX': 'YES', 'APPLICATION_EXTENSION_API_ONLY': 'YES', 'SKIP_INSTALL': 'YES',
        'LD_RUNPATH_SEARCH_PATHS': '$(inherited) @executable_path/../Frameworks @executable_path/../../../../Frameworks',
        'SWIFT_EMIT_LOC_STRINGS': 'NO',
        'SWIFT_OPTIMIZATION_LEVEL': '-Onone' if config == 'Debug' else '-O',
        'DEBUG_INFORMATION_FORMAT': 'dwarf' if config == 'Debug' else 'dwarf-with-dsym',
        'SWIFT_ACTIVE_COMPILATION_CONDITIONS': 'DEBUG' if config == 'Debug' else '',
    }
    widget_config_ids.append(add('widgets:' + config, '{isa = XCBuildConfiguration; buildSettings = {' + ''.join(k + ' = ' + q(v) + ';' for k, v in settings.items()) + '}; name = ' + config + ';}'))
    center = {
        'PRODUCT_NAME': 'NovaWidgetCenter', 'MACOSX_DEPLOYMENT_TARGET': '15.0', 'SDKROOT': 'macosx', 'SUPPORTED_PLATFORMS': 'macosx',
        'ARCHS': 'arm64', 'SWIFT_VERSION': '6.0', 'SWIFT_STRICT_CONCURRENCY': 'complete', 'SKIP_INSTALL': 'YES',
        # Library evolution keeps the non-public WidgetKit import out of the module's clients.
        'BUILD_LIBRARY_FOR_DISTRIBUTION': 'YES', 'CODE_SIGN_IDENTITY': '-', 'CODE_SIGN_STYLE': 'Automatic',
        'SWIFT_OPTIMIZATION_LEVEL': '-Onone' if config == 'Debug' else '-O',
        'DEBUG_INFORMATION_FORMAT': 'dwarf' if config == 'Debug' else 'dwarf-with-dsym',
    }
    saver = {
        'PRODUCT_NAME': 'NovaSaver', 'PRODUCT_BUNDLE_IDENTIFIER': BUNDLE_ID + '.saver', 'WRAPPER_EXTENSION': 'saver',
        'MACOSX_DEPLOYMENT_TARGET': '15.0', 'SDKROOT': 'macosx', 'SUPPORTED_PLATFORMS': 'macosx', 'ALWAYS_SEARCH_USER_PATHS': 'NO',
        'ARCHS': 'arm64', 'SWIFT_VERSION': '6.0', 'SWIFT_STRICT_CONCURRENCY': 'complete', 'SKIP_INSTALL': 'YES',
        'GENERATE_INFOPLIST_FILE': 'YES', 'INFOPLIST_KEY_NSPrincipalClass': 'NovaSaverView', 'INFOPLIST_KEY_CFBundleDisplayName': 'Nova',
        'MARKETING_VERSION': '1.0.1', 'CURRENT_PROJECT_VERSION': '24',
        'CODE_SIGN_STYLE': 'Automatic', 'CODE_SIGN_IDENTITY': '-', 'ENABLE_HARDENED_RUNTIME': 'YES',
        'SWIFT_OPTIMIZATION_LEVEL': '-Onone' if config == 'Debug' else '-O',
        'DEBUG_INFORMATION_FORMAT': 'dwarf' if config == 'Debug' else 'dwarf-with-dsym',
    }
    saver_config_ids.append(add('saver:' + config, '{isa = XCBuildConfiguration; buildSettings = {' + ''.join(k + ' = ' + q(v) + ';' for k, v in saver.items()) + '}; name = ' + config + ';}'))
    center_config_ids.append(add('center:' + config, '{isa = XCBuildConfiguration; buildSettings = {' + ''.join(k + ' = ' + q(v) + ';' for k, v in center.items()) + '}; name = ' + config + ';}'))
    # Project level stays minimal so neither target inherits the other's identity, plist or entitlements.
    shared = {'MACOSX_DEPLOYMENT_TARGET': '15.0', 'SDKROOT': 'macosx', 'SWIFT_VERSION': '6.0', 'ALWAYS_SEARCH_USER_PATHS': 'NO'}
    project_config_ids.append(add('project:' + config, '{isa = XCBuildConfiguration; buildSettings = {' + ''.join(k + ' = ' + q(v) + ';' for k, v in shared.items()) + '}; name = ' + config + ';}'))
widget_configs = add('widget-config-list', '{isa = XCConfigurationList; buildConfigurations = ' + array(widget_config_ids) + '; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;}')
center_configs = add('center-config-list', '{isa = XCConfigurationList; buildConfigurations = ' + array(center_config_ids) + '; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;}')
saver_configs = add('saver-config-list', '{isa = XCConfigurationList; buildConfigurations = ' + array(saver_config_ids) + '; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;}')
project_configs = add('project-config-list', '{isa = XCConfigurationList; buildConfigurations = ' + array(project_config_ids) + '; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;}')
widget_target = add('widget-target', '{isa = PBXNativeTarget; buildConfigurationList = ' + widget_configs + '; buildPhases = ' + array([widget_source_phase, widget_framework_phase, widget_resource_phase]) + '; buildRules = (); dependencies = (); name = NovaWidgets; productName = NovaWidgets; productReference = ' + widget_product + '; productType = "com.apple.product-type.app-extension";}')
center_target = add('center-target', '{isa = PBXNativeTarget; buildConfigurationList = ' + center_configs + '; buildPhases = ' + array([center_source_phase]) + '; buildRules = (); dependencies = (); name = NovaWidgetCenter; productName = NovaWidgetCenter; productReference = ' + center_product + '; productType = "com.apple.product-type.library.static";}')
saver_target = add('saver-target', '{isa = PBXNativeTarget; buildConfigurationList = ' + saver_configs + '; buildPhases = ' + array([saver_source_phase]) + '; buildRules = (); dependencies = (); name = NovaSaver; productName = NovaSaver; productReference = ' + saver_product + '; productType = "com.apple.product-type.bundle";}')
project_id = ident('project')
center_proxy = add('center-proxy', '{isa = PBXContainerItemProxy; containerPortal = ' + project_id + '; proxyType = 1; remoteGlobalIDString = ' + center_target + '; remoteInfo = NovaWidgetCenter;}')
center_dependency = add('center-dependency', '{isa = PBXTargetDependency; target = ' + center_target + '; targetProxy = ' + center_proxy + ';}')
proxy = add('widget-proxy', '{isa = PBXContainerItemProxy; containerPortal = ' + project_id + '; proxyType = 1; remoteGlobalIDString = ' + widget_target + '; remoteInfo = NovaWidgets;}')
dependency = add('widget-dependency', '{isa = PBXTargetDependency; target = ' + widget_target + '; targetProxy = ' + proxy + ';}')
saver_proxy = add('saver-proxy', '{isa = PBXContainerItemProxy; containerPortal = ' + project_id + '; proxyType = 1; remoteGlobalIDString = ' + saver_target + '; remoteInfo = NovaSaver;}')
saver_dependency = add('saver-dependency', '{isa = PBXTargetDependency; target = ' + saver_target + '; targetProxy = ' + saver_proxy + ';}')
target = add('target', '{isa = PBXNativeTarget; buildConfigurationList = ' + configs + '; buildPhases = ' + array([source_phase, framework_phase, resource_phase, embed_phase, embed_saver_phase]) + '; buildRules = (); dependencies = ' + array([center_dependency, dependency, saver_dependency]) + '; name = Nova; productName = Nova; productReference = ' + product + '; productType = "com.apple.product-type.application";}')
project = add('project', '{isa = PBXProject; attributes = {LastUpgradeCheck = 2600;}; buildConfigurationList = ' + project_configs + '; compatibilityVersion = "Xcode 16.0"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en,tr,Base); mainGroup = ' + main + '; productRefGroup = ' + product_group + '; projectDirPath = ""; projectRoot = ""; targets = ' + array([target, widget_target, center_target, saver_target]) + ';}')
directory = ROOT / 'Nova.xcodeproj'; directory.mkdir(exist_ok=True)
(directory / 'project.pbxproj').write_text('// !$*UTF8*$!\n{archiveVersion = 1; classes = {}; objectVersion = 77; objects = {\n' + '\n'.join(key + ' = ' + value + ';' for key, value in objects.items()) + '\n}; rootObject = ' + project + ';}\n')
print('Nova.xcodeproj:', len(files), 'Swift sources;', len(widget_files), 'in NovaWidgets')
