"""Writes the small Xcode project used to obtain signing profiles. Real builds use SwiftPM."""
import os, plistlib, sys
team, out = sys.argv[1], sys.argv[2]
n = iter(range(1, 999)); objects = {}
def add(isa, **values): key = "%024X" % next(n); objects[key] = {"isa": isa, **values}; return key
def configs(settings): return add("XCConfigurationList", buildConfigurations=[add("XCBuildConfiguration", name="Debug", buildSettings=settings)], defaultConfigurationIsVisible="0", defaultConfigurationName="Debug")
here = os.path.dirname(os.path.abspath(__file__))
source = add("PBXFileReference", lastKnownFileType="sourcecode.swift", path=here + "/stub.swift", sourceTree="<absolute>")
targets, products = [], []
for name, kind, suffix, bundle, entitlements, plist in [
    ("TheaCameraSigning", "com.apple.product-type.system-extension", "systemextension", "dev.bensinclair.thea.camera", "extension", "Camera/Info.plist"),
    ("TheaSigning", "com.apple.product-type.application", "app", "dev.bensinclair.thea", "app", "Info.plist")]:
    product = add("PBXFileReference", explicitFileType="wrapper." + ("application" if suffix == "app" else "system-extension"), path=f"{name}.{suffix}", sourceTree="BUILT_PRODUCTS_DIR"); products.append(product)
    sources = add("PBXSourcesBuildPhase", buildActionMask="2147483647", files=[add("PBXBuildFile", fileRef=source)], runOnlyForDeploymentPostprocessing="0")
    targets.append(add("PBXNativeTarget", name=name, productName=name, productType=kind, productReference=product, buildPhases=[sources], buildRules=[], dependencies=[], buildConfigurationList=configs({
        "PRODUCT_NAME": name, "PRODUCT_BUNDLE_IDENTIFIER": bundle, "CODE_SIGN_ENTITLEMENTS": f"{out}/{entitlements}.entitlements", "INFOPLIST_FILE": f"{out}/{entitlements}.plist", "EXECUTABLE_NAME": "Thea" if suffix == "app" else "TheaCamera"})))
root = add("PBXProject", buildConfigurationList=configs({"SDKROOT": "macosx", "MACOSX_DEPLOYMENT_TARGET": "14.0", "SWIFT_VERSION": "5.0", "CODE_SIGN_STYLE": "Automatic", "DEVELOPMENT_TEAM": team, "CODE_SIGN_IDENTITY": "Apple Development"}),
    compatibilityVersion="Xcode 14.0", mainGroup=add("PBXGroup", children=[source] + products, sourceTree="<group>"), targets=targets, projectDirPath="", projectRoot="", hasScannedForEncodings="0", knownRegions=["en"])
os.makedirs(f"{out}/Signing.xcodeproj", exist_ok=True)
with open(f"{out}/Signing.xcodeproj/project.pbxproj", "wb") as file: plistlib.dump({"archiveVersion": "1", "classes": {}, "objectVersion": "56", "objects": objects, "rootObject": root}, file)
