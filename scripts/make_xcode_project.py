#!/usr/bin/env python3
"""Writes Xcode/TennisAnalyzer.xcodeproj, the project for iPhone, iPad and Mac.

Run it again after adding, renaming or deleting a file in Sources/TennisAnalyzerApp:

    python3 scripts/make_xcode_project.py

The engine (TennisKit) is used as a local Swift package, so its files need no listing.
Your signing team is kept when the project is written again.
"""
import json
import re
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
XCODE = ROOT / "Xcode"
PROJECT = XCODE / "TennisAnalyzer.xcodeproj"
APP_SOURCES = ROOT / "Sources" / "TennisAnalyzerApp"
NAME = "Tennis Analyzer"
BUNDLE_ID = "local.tennisanalyzer.app"


def uid(n: int) -> str:
    return f"7E2215{n:018X}"


def quote(s: str) -> str:
    return s if re.fullmatch(r"[A-Za-z0-9_./]+", s) else '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def settings_block(settings: dict, indent: str) -> str:
    out = []
    for key in sorted(settings):
        value = settings[key]
        if isinstance(value, list):
            items = "".join(f"{indent}\t{quote(v)},\n" for v in value)
            out.append(f"{indent}{quote(key)} = (\n{items}{indent});\n")
        else:
            out.append(f"{indent}{quote(key)} = {quote(value)};\n")
    return "".join(out)


def previous(setting: str) -> str:
    """A value the user may have changed in Xcode."""
    file = PROJECT / "project.pbxproj"
    if not file.exists():
        return ""
    found = re.search(rf"\b{setting} = \"?([^\";]+)\"?;", file.read_text())
    return found.group(1) if found else ""


team = previous("DEVELOPMENT_TEAM")
bundle_id = previous("PRODUCT_BUNDLE_IDENTIFIER") or BUNDLE_ID
sources = sorted(p.name for p in APP_SOURCES.glob("*.swift"))

common = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "COPY_PHASE_STRIP": "NO",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
    "GCC_C_LANGUAGE_STANDARD": "gnu17",
    "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
    "MACOSX_DEPLOYMENT_TARGET": "14.0",
    "SDKROOT": "auto",
    "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator macosx",
    "SUPPORTS_MACCATALYST": "NO",
    "SWIFT_VERSION": "5.0",
    "TARGETED_DEVICE_FAMILY": "1,2",
}
debug = common | {
    "DEBUG_INFORMATION_FORMAT": "dwarf",
    "ENABLE_TESTABILITY": "YES",
    "GCC_OPTIMIZATION_LEVEL": "0",
    "GCC_PREPROCESSOR_DEFINITIONS": ["DEBUG=1", "$(inherited)"],
    "ONLY_ACTIVE_ARCH": "YES",
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG $(inherited)",
    "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
}
release = common | {
    "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
    "ENABLE_NS_ASSERTIONS": "NO",
    "SWIFT_COMPILATION_MODE": "wholemodule",
    "VALIDATE_PRODUCT": "YES",
}
target = {
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
    "CODE_SIGN_STYLE": "Automatic",
    "CODE_SIGN_IDENTITY[sdk=macosx*]": "-",
    "GENERATE_INFOPLIST_FILE": "YES",
    "INFOPLIST_FILE": "Info.plist",
    "INFOPLIST_KEY_CFBundleDisplayName": NAME,
    "INFOPLIST_KEY_LSApplicationCategoryType": "public.app-category.sports",
    # "Save Video" and "Save Image" in the iPhone's share menu ask for this.
    "INFOPLIST_KEY_NSPhotoLibraryAddUsageDescription": "Clips and pictures you share from a session can be saved to your photos.",
    "INFOPLIST_KEY_UIApplicationSceneManifest_Generation[sdk=iphone*]": "YES",
    "INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents[sdk=iphone*]": "YES",
    "INFOPLIST_KEY_UILaunchScreen_Generation[sdk=iphone*]": "YES",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad":
        "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone":
        "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight",
    "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
    "LD_RUNPATH_SEARCH_PATHS[sdk=macosx*]": ["$(inherited)", "@executable_path/../Frameworks"],
    "PRODUCT_BUNDLE_IDENTIFIER": bundle_id,
    "PRODUCT_NAME": "$(TARGET_NAME)",
}
if team:
    target["DEVELOPMENT_TEAM"] = team

PROJECT_ID, MAIN_GROUP, APP_GROUP, PRODUCTS, TARGET = uid(1), uid(2), uid(3), uid(4), uid(5)
PRODUCT, PACKAGE, PACKAGE_PRODUCT, KIT_BUILD = uid(6), uid(7), uid(8), uid(9)
ASSETS, ASSETS_BUILD, PLIST = uid(10), uid(11), uid(12)
SOURCES, FRAMEWORKS, RESOURCES = uid(13), uid(14), uid(15)
PROJECT_CONFIGS, TARGET_CONFIGS = uid(16), uid(17)
P_DEBUG, P_RELEASE, T_DEBUG, T_RELEASE = uid(18), uid(19), uid(20), uid(21)
REFERENCE, REFERENCE_BUILD = uid(22), uid(23)
VERSION_CONFIG = uid(24)
# The videos of somebody to learn from are copied into the app as a folder, if they are there.
has_reference = (ROOT / "Reference").is_dir()
refs = {f: uid(100 + i) for i, f in enumerate(sources)}
builds = {f: uid(300 + i) for i, f in enumerate(sources)}


def lines(items) -> str:
    return "".join(items)


def configuration(cid: str, name: str, settings: dict) -> str:
    base = f"\t\t\tbaseConfigurationReference = {VERSION_CONFIG} /* Version.xcconfig */;\n" if cid in (T_DEBUG, T_RELEASE) else ""
    return (f"\t\t{cid} /* {name} */ = {{\n\t\t\tisa = XCBuildConfiguration;\n{base}\t\t\tbuildSettings = {{\n"
            f"{settings_block(settings, chr(9) * 4)}\t\t\t}};\n\t\t\tname = {name};\n\t\t}};\n")


def configuration_list(cid: str, owner: str, ids) -> str:
    return (f"\t\t{cid} /* Build configuration list for {owner} */ = {{\n\t\t\tisa = XCConfigurationList;\n"
            f"\t\t\tbuildConfigurations = (\n\t\t\t\t{ids[0]} /* Debug */,\n\t\t\t\t{ids[1]} /* Release */,\n\t\t\t);\n"
            f"\t\t\tdefaultConfigurationIsVisible = 0;\n\t\t\tdefaultConfigurationName = Release;\n\t\t}};\n")


pbx = f"""// !$*UTF8*$!
{{
	archiveVersion = 1;
	classes = {{
	}};
	objectVersion = 60;
	objects = {{

/* Begin PBXBuildFile section */
		{KIT_BUILD} /* TennisKit in Frameworks */ = {{isa = PBXBuildFile; productRef = {PACKAGE_PRODUCT} /* TennisKit */; }};
		{ASSETS_BUILD} /* Assets.xcassets in Resources */ = {{isa = PBXBuildFile; fileRef = {ASSETS} /* Assets.xcassets */; }};
{f"		{REFERENCE_BUILD} /* Reference in Resources */ = {{isa = PBXBuildFile; fileRef = {REFERENCE} /* Reference */; }};{chr(10)}" if has_reference else ""}{lines(f"		{builds[f]} /* {f} in Sources */ = {{isa = PBXBuildFile; fileRef = {refs[f]} /* {f} */; }};{chr(10)}" for f in sources)}/* End PBXBuildFile section */

/* Begin PBXFileReference section */
		{PRODUCT} /* {NAME}.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = "{NAME}.app"; sourceTree = BUILT_PRODUCTS_DIR; }};
		{ASSETS} /* Assets.xcassets */ = {{isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Assets.xcassets; sourceTree = "<group>"; }};
		{PLIST} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = "<group>"; }};
		{VERSION_CONFIG} /* Version.xcconfig */ = {{isa = PBXFileReference; lastKnownFileType = text.xcconfig; path = Version.xcconfig; sourceTree = "<group>"; }};
{f"		{REFERENCE} /* Reference */ = {{isa = PBXFileReference; lastKnownFileType = folder; name = Reference; path = ../Reference; sourceTree = {quote('<group>')}; }};{chr(10)}" if has_reference else ""}{lines(f"		{refs[f]} /* {f} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {quote(f)}; sourceTree = {quote('<group>')}; }};{chr(10)}" for f in sources)}/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
		{FRAMEWORKS} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{KIT_BUILD} /* TennisKit in Frameworks */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
		{MAIN_GROUP} = {{
			isa = PBXGroup;
			children = (
				{APP_GROUP} /* TennisAnalyzerApp */,
				{ASSETS} /* Assets.xcassets */,
				{PLIST} /* Info.plist */,
				{VERSION_CONFIG} /* Version.xcconfig */,
{f"				{REFERENCE} /* Reference */,{chr(10)}" if has_reference else ""}				{PRODUCTS} /* Products */,
			);
			sourceTree = "<group>";
		}};
		{APP_GROUP} /* TennisAnalyzerApp */ = {{
			isa = PBXGroup;
			children = (
{lines(f"				{refs[f]} /* {f} */,{chr(10)}" for f in sources)}			);
			name = TennisAnalyzerApp;
			path = ../Sources/TennisAnalyzerApp;
			sourceTree = "<group>";
		}};
		{PRODUCTS} /* Products */ = {{
			isa = PBXGroup;
			children = (
				{PRODUCT} /* {NAME}.app */,
			);
			name = Products;
			sourceTree = "<group>";
		}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
		{TARGET} /* {NAME} */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {TARGET_CONFIGS} /* Build configuration list for PBXNativeTarget "{NAME}" */;
			buildPhases = (
				{SOURCES} /* Sources */,
				{FRAMEWORKS} /* Frameworks */,
				{RESOURCES} /* Resources */,
			);
			buildRules = (
			);
			dependencies = (
			);
			name = "{NAME}";
			packageProductDependencies = (
				{PACKAGE_PRODUCT} /* TennisKit */,
			);
			productName = "{NAME}";
			productReference = {PRODUCT} /* {NAME}.app */;
			productType = "com.apple.product-type.application";
		}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
		{PROJECT_ID} /* Project object */ = {{
			isa = PBXProject;
			attributes = {{
				BuildIndependentTargetsInParallel = 1;
				LastSwiftUpdateCheck = 1600;
				LastUpgradeCheck = 1600;
				TargetAttributes = {{
					{TARGET} = {{
						CreatedOnToolsVersion = 16.0;
					}};
				}};
			}};
			buildConfigurationList = {PROJECT_CONFIGS} /* Build configuration list for PBXProject "TennisAnalyzer" */;
			compatibilityVersion = "Xcode 15.0";
			developmentRegion = en;
			hasScannedForEncodings = 0;
			knownRegions = (
				en,
				Base,
			);
			mainGroup = {MAIN_GROUP};
			packageReferences = (
				{PACKAGE} /* XCLocalSwiftPackageReference ".." */,
			);
			productRefGroup = {PRODUCTS} /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				{TARGET} /* {NAME} */,
			);
		}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
		{RESOURCES} /* Resources */ = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{ASSETS_BUILD} /* Assets.xcassets in Resources */,
{f"				{REFERENCE_BUILD} /* Reference in Resources */,{chr(10)}" if has_reference else ""}			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
		{SOURCES} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{lines(f"				{builds[f]} /* {f} in Sources */,{chr(10)}" for f in sources)}			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
{configuration(P_DEBUG, "Debug", debug)}{configuration(P_RELEASE, "Release", release)}{configuration(T_DEBUG, "Debug", target)}{configuration(T_RELEASE, "Release", target)}/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
{configuration_list(PROJECT_CONFIGS, 'PBXProject "TennisAnalyzer"', (P_DEBUG, P_RELEASE))}{configuration_list(TARGET_CONFIGS, f'PBXNativeTarget "{NAME}"', (T_DEBUG, T_RELEASE))}/* End XCConfigurationList section */

/* Begin XCLocalSwiftPackageReference section */
		{PACKAGE} /* XCLocalSwiftPackageReference ".." */ = {{
			isa = XCLocalSwiftPackageReference;
			relativePath = ..;
		}};
/* End XCLocalSwiftPackageReference section */

/* Begin XCSwiftPackageProductDependency section */
		{PACKAGE_PRODUCT} /* TennisKit */ = {{
			isa = XCSwiftPackageProductDependency;
			package = {PACKAGE} /* XCLocalSwiftPackageReference ".." */;
			productName = TennisKit;
		}};
/* End XCSwiftPackageProductDependency section */
	}};
	rootObject = {PROJECT_ID} /* Project object */;
}}
"""

reference = f"""<BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{TARGET}"
               BuildableName = "{NAME}.app"
               BlueprintName = "{NAME}"
               ReferencedContainer = "container:TennisAnalyzer.xcodeproj">
            </BuildableReference>"""
scheme = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            {reference}
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction
      buildConfiguration = "Release"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
            {reference}
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
            {reference}
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""

# Videos can be sent to the app from Files, Mail, … ("Open in").
plist = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDocumentTypes</key>
	<array>
		<dict>
			<key>CFBundleTypeName</key>
			<string>Video</string>
			<key>CFBundleTypeRole</key>
			<string>Viewer</string>
			<key>LSHandlerRank</key>
			<string>Alternate</string>
			<key>LSItemContentTypes</key>
			<array>
				<string>public.movie</string>
			</array>
		</dict>
	</array>
	<key>LSSupportsOpeningDocumentsInPlace</key>
	<false/>
</dict>
</plist>
"""

schemes = PROJECT / "xcshareddata" / "xcschemes"
workspace = PROJECT / "project.xcworkspace"
schemes.mkdir(parents=True, exist_ok=True)
workspace.mkdir(parents=True, exist_ok=True)
(PROJECT / "project.pbxproj").write_text(pbx)
(schemes / f"{NAME}.xcscheme").write_text(scheme)
(workspace / "contents.xcworkspacedata").write_text(
    '<?xml version="1.0" encoding="UTF-8"?>\n<Workspace\n   version = "1.0">\n   <FileRef\n      location = "self:">\n   </FileRef>\n</Workspace>\n')
(XCODE / "Info.plist").write_text(plist)

# App icon (drawn by scripts/make_icon.swift) and accent color.
info = {"author": "xcode", "version": 1}
assets = XCODE / "Assets.xcassets"
icons = assets / "AppIcon.appiconset"
accent = assets / "AccentColor.colorset"
icons.mkdir(parents=True, exist_ok=True)
accent.mkdir(parents=True, exist_ok=True)
(assets / "Contents.json").write_text(json.dumps({"info": info}, indent=2) + "\n")
(accent / "Contents.json").write_text(json.dumps({"colors": [{"idiom": "universal", "color": {
    "color-space": "srgb", "components": {"red": "0.100", "green": "0.520", "blue": "0.360", "alpha": "1.000"}}}], "info": info}, indent=2) + "\n")
drawn = ROOT / "build"
if not (drawn / "AppIcon-ios-1024.png").exists():
    subprocess.run(["swift", str(ROOT / "scripts" / "make_icon.swift"), str(drawn)], check=True)
images = [{"filename": "AppIcon-ios-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}]
shutil.copy(drawn / "AppIcon-ios-1024.png", icons)
for points in (16, 32, 128, 256, 512):
    for scale in (1, 2):
        name = f"icon_{points}x{points}{'@2x' if scale == 2 else ''}.png"
        shutil.copy(drawn / "AppIcon.iconset" / name, icons)
        images.append({"filename": name, "idiom": "mac", "scale": f"{scale}x", "size": f"{points}x{points}"})
(icons / "Contents.json").write_text(json.dumps({"images": images, "info": info}, indent=2) + "\n")

print(f"Wrote {PROJECT.relative_to(ROOT)} with {len(sources)} source files.")
