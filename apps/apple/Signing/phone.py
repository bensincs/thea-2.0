"""Writes the Xcode project for the iPhone build. It uses the same package and entry point as the Mac app."""
import json, os, plistlib, sys, time
team, out = sys.argv[1], sys.argv[2]
root_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
version = json.load(open(root_dir + "/../../package.json"))["version"]
n = iter(range(1, 999)); objects = {}
def add(isa, **values): key = "%024X" % next(n); objects[key] = {"isa": isa, **values}; return key
def configs(settings): return add("XCConfigurationList", buildConfigurations=[add("XCBuildConfiguration", name=name, buildSettings={**settings, **extra}) for name, extra in [("Debug", {"ONLY_ACTIVE_ARCH": "YES", "SWIFT_OPTIMIZATION_LEVEL": "-Onone"}), ("Release", {"SWIFT_COMPILATION_MODE": "wholemodule"})]], defaultConfigurationIsVisible="0", defaultConfigurationName="Release")
sources = [add("PBXFileReference", lastKnownFileType="sourcecode.swift", path=root_dir + "/Sources/Thea/" + name, sourceTree="<absolute>") for name in ["main.swift", "Shortcuts.swift"]]
assets = add("PBXFileReference", lastKnownFileType="folder.assetcatalog", path=out + "/Assets.xcassets", sourceTree="<absolute>")
privacy = add("PBXFileReference", lastKnownFileType="text.xml", path=root_dir + "/PrivacyInfo.xcprivacy", sourceTree="<absolute>")
product = add("PBXFileReference", explicitFileType="wrapper.application", path="Thea.app", sourceTree="BUILT_PRODUCTS_DIR")
package = add("XCLocalSwiftPackageReference", relativePath=os.path.relpath(root_dir, out))
kit = add("XCSwiftPackageProductDependency", productName="TheaKit")
def phase(isa, files): return add(isa, buildActionMask="2147483647", files=files, runOnlyForDeploymentPostprocessing="0")
target = add("PBXNativeTarget", name="TheaPhone", productName="Thea", productType="com.apple.product-type.application", productReference=product, buildRules=[], dependencies=[], packageProductDependencies=[kit],
    buildPhases=[phase("PBXSourcesBuildPhase", [add("PBXBuildFile", fileRef=source) for source in sources]), phase("PBXFrameworksBuildPhase", [add("PBXBuildFile", productRef=kit)]), phase("PBXResourcesBuildPhase", [add("PBXBuildFile", fileRef=assets), add("PBXBuildFile", fileRef=privacy)])],
    buildConfigurationList=configs({"PRODUCT_NAME": "Thea", **({"CODE_SIGN_STYLE": "Manual", "CODE_SIGN_IDENTITY": "Apple Distribution", "PROVISIONING_PROFILE_SPECIFIER": "Thea App Store"} if "store" in sys.argv else {"CODE_SIGN_STYLE": "Automatic"}), "MARKETING_VERSION": version, "CURRENT_PROJECT_VERSION": time.strftime("%Y%m%d%H%M", time.gmtime()), "PRODUCT_BUNDLE_IDENTIFIER": "app.theaagent", "INFOPLIST_FILE": root_dir + "/Phone.plist", "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon", "ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS": "YES", "TARGETED_DEVICE_FAMILY": "1,2", "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks"}))
root = add("PBXProject", buildConfigurationList=configs({"SDKROOT": "iphoneos", "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator", "IPHONEOS_DEPLOYMENT_TARGET": "17.0", "SWIFT_VERSION": "5.0", "DEVELOPMENT_TEAM": team}),
    compatibilityVersion="Xcode 14.0", mainGroup=add("PBXGroup", children=[*sources, assets, privacy, product], sourceTree="<group>"), packageReferences=[package], targets=[target], projectDirPath="", projectRoot="", hasScannedForEncodings="0", knownRegions=["en"])
os.makedirs(f"{out}/Thea.xcodeproj", exist_ok=True)
with open(f"{out}/Thea.xcodeproj/project.pbxproj", "wb") as file: plistlib.dump({"archiveVersion": "1", "classes": {}, "objectVersion": "60", "objects": objects, "rootObject": root}, file)
