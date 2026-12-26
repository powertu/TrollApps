#!/usr/bin/env python3
"""Generate a deterministic, zero-dependency Xcode project for TrollApps.

Run from repository root:
    python3 scripts/generate_xcodeproj.py
"""

import hashlib
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC_ROOT = ROOT / "TrollApps" / "TrollApps"
PROJ_DIR = ROOT / "TrollApps" / "TrollApps.xcodeproj"

PRODUCT_NAME = "TrollApps"
BUNDLE_ID = "org.resonance.store"
DEPLOYMENT_TARGET = "16.0"


def uid(*parts: str) -> str:
    raw = "|".join(parts).encode("utf-8")
    return hashlib.sha1(raw).hexdigest()[:24].upper()


def q(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def collect_files():
    swift, objc, resources = [], [], []
    for path in sorted(SRC_ROOT.rglob("*")):
        if not path.is_file():
            continue
        rel = path.relative_to(SRC_ROOT).as_posix()
        if rel.startswith("Assets.xcassets/"):
            continue
        if path.suffix == ".swift":
            swift.append(rel)
        elif path.suffix in (".m", ".mm", ".c"):
            objc.append(rel)
        elif rel == "Assets.xcassets":
            resources.append(rel)
    return swift, objc, ["Assets.xcassets"]


def main():
    swift_files, objc_files, asset_folders = collect_files()
    all_sources = swift_files + objc_files
    PROJ_DIR.mkdir(parents=True, exist_ok=True)

    lines = []
    add = lines.append

    add("// !$*UTF8*$!")
    add("{")
    add("\tarchiveVersion = 1;")
    add("\tclasses = {")
    add("\t};")
    add("\tobjectVersion = 56;")
    add("\tobjects = {")

    # --- PBXBuildFile -----------------------------------------------------
    add("/* Begin PBXBuildFile section */")
    for rel in all_sources:
        add(f"\t\t{uid('build', rel)} /* {Path(rel).name} in Sources */ = {{isa = PBXBuildFile; fileRef = {uid('ref', rel)} /* {Path(rel).name} */; }};")
    for rel in asset_folders:
        add(f"\t\t{uid('build', rel)} /* {rel} in Resources */ = {{isa = PBXBuildFile; fileRef = {uid('ref', rel)} /* {rel} */; }};")
    add(f"\t\t{uid('build', 'SpringBoardFoundation.tbd')} /* SpringBoardFoundation.tbd in Frameworks */ = {{isa = PBXBuildFile; fileRef = {uid('ref', 'SpringBoardFoundation.tbd')} /* SpringBoardFoundation.tbd */; }};")
    add("/* End PBXBuildFile section */")

    # --- PBXFileReference -------------------------------------------------
    add("/* Begin PBXFileReference section */")
    for rel in all_sources:
        last_known = "sourcecode.swift" if rel.endswith(".swift") else "sourcecode.c.objc"
        add(f"\t\t{uid('ref', rel)} /* {Path(rel).name} */ = {{isa = PBXFileReference; lastKnownFileType = {last_known}; path = {q(Path(rel).name)}; sourceTree = \"<group>\"; }};")
    for rel in asset_folders:
        add(f"\t\t{uid('ref', rel)} /* {rel} */ = {{isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = {q(rel)}; sourceTree = \"<group>\"; }};")
    add(f"\t\t{uid('ref', 'Info.plist')} /* Info.plist */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = \"<group>\"; }};")
    add(f"\t\t{uid('ref', 'entitlements')} /* TrollApps.entitlements */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.entitlements; path = TrollApps.entitlements; sourceTree = \"<group>\"; }};")
    add(f"\t\t{uid('ref', 'bridging')} /* TrollApps-Bridging-Header.h */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.c.h; path = \"TrollApps-Bridging-Header.h\"; sourceTree = \"<group>\"; }};")
    add(f"\t\t{uid('ref', 'SpringBoardFoundation.tbd')} /* SpringBoardFoundation.tbd */ = {{isa = PBXFileReference; lastKnownFileType = \"sourcecode.text-based-dylib-definition\"; name = SpringBoardFoundation.tbd; path = SpringBoardFoundation.tbd; sourceTree = \"<group>\"; }};")
    add(f"\t\t{uid('product')} /* {PRODUCT_NAME}.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = {PRODUCT_NAME}.app; sourceTree = BUILT_PRODUCTS_DIR; }};")
    add("/* End PBXFileReference section */")

    # --- PBXFrameworksBuildPhase ------------------------------------------
    add("/* Begin PBXFrameworksBuildPhase section */")
    add(f"\t\t{uid('phase', 'frameworks')} /* Frameworks */ = {{")
    add("\t\t\tisa = PBXFrameworksBuildPhase;")
    add("\t\t\tbuildActionMask = 2147483647;")
    add("\t\t\tfiles = (")
    add(f"\t\t\t\t{uid('build', 'SpringBoardFoundation.tbd')} /* SpringBoardFoundation.tbd in Frameworks */,")
    add("\t\t\t);")
    add("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    add("\t\t};")
    add("/* End PBXFrameworksBuildPhase section */")

    # --- PBXGroup ---------------------------------------------------------
    add("/* Begin PBXGroup section */")
    main_group = uid("group", "main")
    add(f"\t\t{main_group} = {{")
    add("\t\t\tisa = PBXGroup;")
    add("\t\t\tchildren = (")
    add(f"\t\t\t\t{uid('group', 'root')} /* {PRODUCT_NAME} */,")
    add(f"\t\t\t\t{uid('product')} /* {PRODUCT_NAME}.app */,")
    add("\t\t\t);")
    add("\t\t\tsourceTree = \"<group>\";")
    add("\t\t};")

    groups = {}
    def group_id(subdir: str) -> str:
        if subdir not in groups:
            groups[subdir] = uid("group", subdir or "root")
        return groups[subdir]

    # Build nested groups automatically from file paths.
    children_by_group = {"": []}
    for rel in all_sources + asset_folders + ["Info.plist", "TrollApps.entitlements", "Bridging/TrollApps-Bridging-Header.h", "SpringBoardFoundation.tbd"]:
        parent = ""
        parts = rel.split("/")[:-1]
        for part in parts:
            current = "/".join([p for p in (parent, part) if p])
            if current not in children_by_group:
                children_by_group[current] = []
                if parent not in children_by_group:
                    children_by_group[parent] = []
                children_by_group[parent].append(("GROUP", current))
            parent = current
        children_by_group.setdefault(parent, []).append(("FILE", rel))

    for subdir, entries in children_by_group.items():
        gid = group_id(subdir)
        add(f"\t\t{gid} /* {subdir or PRODUCT_NAME} */ = {{")
        add("\t\t\tisa = PBXGroup;")
        add("\t\t\tchildren = (")
        for kind, value in entries:
            if kind == "GROUP":
                add(f"\t\t\t\t{group_id(value)} /* {Path(value).name} */,")
            else:
                if value == "Info.plist":
                    ref = uid("ref", "Info.plist")
                elif value == "TrollApps.entitlements":
                    ref = uid("ref", "entitlements")
                elif value == "Bridging/TrollApps-Bridging-Header.h":
                    ref = uid("ref", "bridging")
                elif value == "SpringBoardFoundation.tbd":
                    ref = uid("ref", "SpringBoardFoundation.tbd")
                else:
                    ref = uid("ref", value)
                add(f"\t\t\t\t{ref} /* {Path(value).name} */,")
        add("\t\t\t);")
        add(f"\t\t\tpath = {q(Path(subdir).name) if subdir else q(PRODUCT_NAME)};")
        add("\t\t\tsourceTree = \"<group>\";")
        add("\t\t};")

    add("/* End PBXGroup section */")

    # --- PBXNativeTarget --------------------------------------------------
    target_id = uid("target", PRODUCT_NAME)
    add("/* Begin PBXNativeTarget section */")
    add(f"\t\t{target_id} /* {PRODUCT_NAME} */ = {{")
    add("\t\t\tisa = PBXNativeTarget;")
    add(f"\t\t\tbuildConfigurationList = {uid('cfgList', 'target')} /* Build configuration list for PBXNativeTarget \"{PRODUCT_NAME}\" */;")
    add("\t\t\tbuildPhases = (")
    add(f"\t\t\t\t{uid('phase', 'sources')} /* Sources */,")
    add(f"\t\t\t\t{uid('phase', 'frameworks')} /* Frameworks */,")
    add(f"\t\t\t\t{uid('phase', 'resources')} /* Resources */,")
    add("\t\t\t);")
    add("\t\t\tbuildRules = (")
    add("\t\t\t);")
    add("\t\t\tdependencies = (")
    add("\t\t\t);")
    add(f"\t\t\tname = {PRODUCT_NAME};")
    add(f"\t\t\tproductName = {PRODUCT_NAME};")
    add(f"\t\t\tproductReference = {uid('product')} /* {PRODUCT_NAME}.app */;")
    add("\t\t\tproductType = \"com.apple.product-type.application\";")
    add("\t\t};")
    add("/* End PBXNativeTarget section */")

    # --- PBXProject -------------------------------------------------------
    project_id = uid("project")
    add("/* Begin PBXProject section */")
    add(f"\t\t{project_id} /* Project object */ = {{")
    add("\t\t\tisa = PBXProject;")
    add("\t\t\tattributes = {")
    add("\t\t\t\tBuildIndependentTargetsInParallel = 1;")
    add("\t\t\t\tLastSwiftUpdateCheck = 1530;")
    add("\t\t\t\tLastUpgradeCheck = 1530;")
    add("\t\t\t\tTargetAttributes = {")
    add(f"\t\t\t\t\t{target_id} = {{")
    add("\t\t\t\t\t\tCreatedOnToolsVersion = 15.3;")
    add("\t\t\t\t\t};")
    add("\t\t\t\t};")
    add("\t\t\t};")
    add(f"\t\t\tbuildConfigurationList = {uid('cfgList', 'project')} /* Build configuration list for PBXProject \"{PRODUCT_NAME}\" */;")
    add("\t\t\tcompatibilityVersion = \"Xcode 14.0\";")
    add("\t\t\tdevelopmentRegion = en;")
    add("\t\t\thasScannedForEncodings = 0;")
    add("\t\t\tknownRegions = (")
    add("\t\t\t\ten,")
    add("\t\t\t\tBase,")
    add("\t\t\t);")
    add(f"\t\t\tmainGroup = {main_group};")
    add(f"\t\t\tproductRefGroup = {main_group};")
    add("\t\t\tprojectDirPath = \"\";")
    add("\t\t\tprojectRoot = \"\";")
    add("\t\t\ttargets = (")
    add(f"\t\t\t\t{target_id} /* {PRODUCT_NAME} */,")
    add("\t\t\t);")
    add("\t\t};")
    add("/* End PBXProject section */")

    # --- PBXSourcesBuildPhase ---------------------------------------------
    add("/* Begin PBXSourcesBuildPhase section */")
    add(f"\t\t{uid('phase', 'sources')} /* Sources */ = {{")
    add("\t\t\tisa = PBXSourcesBuildPhase;")
    add("\t\t\tbuildActionMask = 2147483647;")
    add("\t\t\tfiles = (")
    for rel in all_sources:
        add(f"\t\t\t\t{uid('build', rel)} /* {Path(rel).name} in Sources */,")
    add("\t\t\t);")
    add("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    add("\t\t};")
    add("/* End PBXSourcesBuildPhase section */")

    # --- PBXResourcesBuildPhase -------------------------------------------
    add("/* Begin PBXResourcesBuildPhase section */")
    add(f"\t\t{uid('phase', 'resources')} /* Resources */ = {{")
    add("\t\t\tisa = PBXResourcesBuildPhase;")
    add("\t\t\tbuildActionMask = 2147483647;")
    add("\t\t\tfiles = (")
    for rel in asset_folders:
        add(f"\t\t\t\t{uid('build', rel)} /* {rel} in Resources */,")
    add("\t\t\t);")
    add("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
    add("\t\t};")
    add("/* End PBXResourcesBuildPhase section */")

    # --- XCBuildConfiguration ---------------------------------------------
    def build_settings(config: str, is_target: bool):
        s = []
        s.append("\t\t\t\tASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;")
        s.append("\t\t\t\tASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;")
        s.append("\t\t\t\tCLANG_ENABLE_MODULES = YES;")
        s.append("\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;")
        s.append('\t\t\t\tCODE_SIGN_ENTITLEMENTS = "";')
        s.append('\t\t\t\tCODE_SIGN_IDENTITY = "";')
        s.append("\t\t\t\tCODE_SIGNING_ALLOWED = NO;")
        s.append("\t\t\t\tCODE_SIGNING_REQUIRED = NO;")
        s.append("\t\t\t\tCODE_SIGN_STYLE = Manual;")
        s.append("\t\t\t\tENABLE_STRICT_OBJC_MSGSEND = YES;")
        s.append("\t\t\t\tENABLE_TESTABILITY = NO;")
        s.append("\t\t\t\tGCC_NO_COMMON_BLOCKS = YES;")
        s.append(f'\t\t\t\tINFOPLIST_FILE = {PRODUCT_NAME}/Info.plist;')
        s.append(f"\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = {DEPLOYMENT_TARGET};")
        s.append("\t\t\t\tLIBRARY_SEARCH_PATHS = (")
        s.append('\t\t\t\t\t"$(inherited)",')
        s.append('\t\t\t\t\t"$(PROJECT_DIR)/TrollApps",')
        s.append("\t\t\t\t);")
        s.append("\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (")
        s.append('\t\t\t\t\t"$(inherited)",')
        s.append('\t\t\t\t\t"@executable_path/Frameworks",')
        s.append("\t\t\t\t);")
        if is_target:
            s.append(f'\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = {BUNDLE_ID};')
        s.append(f"\t\t\t\tPRODUCT_NAME = \"$(TARGET_NAME)\";")
        s.append('\t\t\t\tPROVISIONING_PROFILE_SPECIFIER = "";')
        s.append(f'\t\t\t\tSDKROOT = iphoneos;')
        s.append(f'\t\t\t\tSWIFT_OBJC_BRIDGING_HEADER = "{PRODUCT_NAME}/Bridging/TrollApps-Bridging-Header.h";')
        s.append("\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = " + ('"-O"' if config == "Release" else '"-Onone"') + ";")
        s.append("\t\t\t\tSWIFT_VERSION = 5.0;")
        s.append('\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";')
        if config == "Debug":
            s.append("\t\t\t\tDEBUG_INFORMATION_FORMAT = dwarf;")
            s.append("\t\t\t\tGCC_OPTIMIZATION_LEVEL = 0;")
            s.append("\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG;")
        else:
            s.append("\t\t\t\tDEBUG_INFORMATION_FORMAT = \"dwarf-with-dsym\";")
            s.append("\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;")
            s.append("\t\t\t\tVALIDATE_PRODUCT = YES;")
        return s

    add("/* Begin XCBuildConfiguration section */")
    for config in ("Debug", "Release"):
        cid = uid("cfg", "project", config)
        add(f"\t\t{cid} /* {config} */ = {{")
        add("\t\t\tisa = XCBuildConfiguration;")
        add("\t\t\tbuildSettings = {")
        add("\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;")
        add("\t\t\t\tCLANG_ENABLE_MODULES = YES;")
        add("\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;")
        add("\t\t\t\tCOPY_PHASE_STRIP = NO;")
        add(f"\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = {DEPLOYMENT_TARGET};")
        add("\t\t\t\tSDKROOT = iphoneos;")
        add("\t\t\t\tSWIFT_VERSION = 5.0;")
        add("\t\t\t};")
        add(f"\t\t\tname = {config};")
        add("\t\t};")

        tid = uid("cfg", "target", config)
        add(f"\t\t{tid} /* {config} */ = {{")
        add("\t\t\tisa = XCBuildConfiguration;")
        add("\t\t\tbuildSettings = {")
        for line in build_settings(config, True):
            add(line)
        add("\t\t\t};")
        add(f"\t\t\tname = {config};")
        add("\t\t};")
    add("/* End XCBuildConfiguration section */")

    # --- XCConfigurationList ----------------------------------------------
    add("/* Begin XCConfigurationList section */")
    for scope, name in (("project", f'PBXProject "{PRODUCT_NAME}"'), ("target", f'PBXNativeTarget "{PRODUCT_NAME}"')):
        cid = uid("cfgList", scope)
        add(f"\t\t{cid} /* Build configuration list for {name} */ = {{")
        add("\t\t\tisa = XCConfigurationList;")
        add("\t\t\tbuildConfigurations = (")
        add(f"\t\t\t\t{uid('cfg', scope, 'Debug')} /* Debug */,")
        add(f"\t\t\t\t{uid('cfg', scope, 'Release')} /* Release */,")
        add("\t\t\t);")
        add("\t\t\tdefaultConfigurationIsVisible = 0;")
        add("\t\t\tdefaultConfigurationName = Release;")
        add("\t\t};")
    add("/* End XCConfigurationList section */")

    add("\t};")
    add(f"\trootObject = {project_id} /* Project object */;")
    add("}")

    (PROJ_DIR / "project.pbxproj").write_text("\n".join(lines) + "\n", encoding="utf-8")

    # --- Shared scheme ----------------------------------------------------
    scheme_dir = PROJ_DIR / "xcshareddata" / "xcschemes"
    scheme_dir.mkdir(parents=True, exist_ok=True)
    scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1530" version="1.7">
   <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
            <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target_id}" BuildableName="{PRODUCT_NAME}.app" BlueprintName="{PRODUCT_NAME}" ReferencedContainer="container:TrollApps.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES">
      <BuildableProductRunnable runnableDebuggingMode="0">
         <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target_id}" BuildableName="{PRODUCT_NAME}.app" BlueprintName="{PRODUCT_NAME}" ReferencedContainer="container:TrollApps.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES">
      <BuildableProductRunnable runnableDebuggingMode="0">
         <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target_id}" BuildableName="{PRODUCT_NAME}.app" BlueprintName="{PRODUCT_NAME}" ReferencedContainer="container:TrollApps.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction buildConfiguration="Debug">
   </AnalyzeAction>
   <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES">
   </ArchiveAction>
</Scheme>
'''
    (scheme_dir / f"{PRODUCT_NAME}.xcscheme").write_text(scheme, encoding="utf-8")

    print(f"Generated Xcode project with {len(all_sources)} source files and {len(asset_folders)} asset catalogs.")


if __name__ == "__main__":
    main()
