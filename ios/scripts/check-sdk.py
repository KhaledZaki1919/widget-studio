#!/usr/bin/env python3
"""Refuses a release made with an SDK older than Apple accepts (ADR-067, Apple's warning ITMS-90725).

    python3 scripts/check-sdk.py toolchain          # before building: the selected Xcode and its iOS SDK
    python3 scripts/check-sdk.py bundle PATH [...]  # after building: an .app, .xcarchive or .ipa and every extension in it

"bundle" reads what Apple reads: DTSDKName and DTXcode in each Info.plist, and the SDK the linker wrote into each binary.
It also refuses a beta Xcode, and a minimum iOS version other than the one in project.yml: a newer SDK must never raise it.
Google's frameworks come built, with the SDK of their maker in their Info.plist; they are listed and don't count, because
Apple's rule is about the app and its extensions (their code is linked into the app, with the app's SDK).
"""
import plistlib
import re
import struct
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

MINIMUM = 27  # From April 2027: iOS 27 SDK, Xcode 27.
PROJECT = Path(__file__).resolve().parent.parent / "project.yml"
IOS, BUILD_VERSION = 2, 0x32


def is_beta(build):
    """Betas carry a four-digit number that starts with 5 (27B5028f); releases and release candidates don't (27A9275)."""
    return bool(re.fullmatch(r"\d+[A-Z]5\d{3}[a-z]?", build))


def deployment_target(text):
    return re.search(r'deploymentTarget:\s*\n\s*iOS: "([\d.]+)"', text).group(1)


def number(version):
    parts = [int(part) for part in str(version).split(".")]
    return tuple(parts + [0] * (3 - len(parts)))


def dotted(packed):
    major, minor, patch = packed >> 16, packed >> 8 & 255, packed & 255
    return f"{major}.{minor}" + (f".{patch}" if patch else "")


def binary_versions(data):
    """(platform, minimum OS, SDK) of each 64-bit slice of a Mach-O file."""
    magic = struct.unpack(">I", data[:4])[0]
    if magic == 0xCAFEBABE:
        count = struct.unpack(">I", data[4:8])[0]
        starts = [struct.unpack(">5I", data[8 + 20 * index:28 + 20 * index])[2] for index in range(count)]
    else:
        starts = [0]
    found = []
    for start in starts:
        if struct.unpack("<I", data[start:start + 4])[0] != 0xFEEDFACF:
            continue
        commands, offset = struct.unpack("<I", data[start + 16:start + 20])[0], start + 32
        for _ in range(commands):
            command, size = struct.unpack("<II", data[offset:offset + 8])
            if command == BUILD_VERSION:
                platform, minimum, sdk = struct.unpack("<III", data[offset + 8:offset + 20])
                found.append((platform, dotted(minimum), dotted(sdk)))
            offset += size
    return found


def bundle_problems(info, binary, target):
    """What is wrong with one built bundle; empty when Apple's rule and ours are met."""
    found = []
    sdk = re.fullmatch(r"iphoneos(\d+(?:\.\d+)*)", str(info.get("DTSDKName", "")))
    if not sdk or number(sdk.group(1)) < (MINIMUM, 0, 0):
        found.append(f"DTSDKName is {info.get('DTSDKName', 'missing')}, needs iphoneos{MINIMUM} or later")
    xcode = str(info.get("DTXcode", ""))
    if not xcode.isdigit() or int(xcode) < MINIMUM * 100:
        found.append(f"DTXcode is {xcode or 'missing'}, needs {MINIMUM}00 or later")
    if is_beta(str(info.get("DTXcodeBuild", ""))):
        found.append(f"built with a beta Xcode ({info['DTXcodeBuild']})")
    if number(info.get("MinimumOSVersion", "0")) != number(target):
        found.append(f"MinimumOSVersion is {info.get('MinimumOSVersion', 'missing')}, project.yml says {target}")
    slices = binary_versions(binary)
    if not slices:
        found.append("its binary names no SDK")
    for platform, minimum, linked in slices:
        if platform != IOS:
            found.append(f"its binary isn't for iOS devices (platform {platform})")
        if number(linked) < (MINIMUM, 0, 0):
            found.append(f"its binary is linked with SDK {linked}")
        if number(minimum) != number(target):
            found.append(f"its binary needs iOS {minimum}, project.yml says {target}")
    return found


def bundles(path):
    """The app and every bundle in it with its own program: extensions, a watch app, and the frameworks others built."""
    root = path / "Products" / "Applications" if path.suffix == ".xcarchive" else path
    apps = [root] if root.suffix == ".app" else sorted(root.glob("*.app"))
    if not apps:
        sys.exit(f"::error::No app in {path}")
    for app in apps:
        yield app
        yield from sorted(inner for kind in ("appex", "framework", "app") for inner in app.rglob(f"*.{kind}") if (inner / "Info.plist").exists())


def check_bundle(path, target):
    failed = False
    for bundle in bundles(path):
        info = plistlib.loads((bundle / "Info.plist").read_bytes())
        binary = (bundle / info["CFBundleExecutable"]).read_bytes()
        others = bundle.suffix == ".framework"
        found = [] if others else bundle_problems(info, binary, target)
        linked = ", ".join(f"iOS {minimum}+ with SDK {sdk}" for _, minimum, sdk in binary_versions(binary))
        print(f"{'PROBLEM' if found else 'listed' if others else 'ok'}: {bundle.name}: DTSDKName {info.get('DTSDKName')}, DTXcode {info.get('DTXcode')} "
              f"({info.get('DTXcodeBuild')}), MinimumOSVersion {info.get('MinimumOSVersion')}, binary {linked}")
        for problem in found:
            print(f"::error::{bundle.name}: {problem}")
        failed |= bool(found)
    return failed


def toolchain_problems(xcode, sdk):
    version, build = re.search(r"Xcode ([\d.]+)\s+Build version (\S+)", xcode).groups()
    found = []
    if number(version) < (MINIMUM, 0, 0):
        found.append(f"Xcode {version} is selected, needs {MINIMUM} or later")
    if number(sdk) < (MINIMUM, 0, 0):
        found.append(f"the iOS SDK is {sdk}, needs {MINIMUM} or later")
    if is_beta(build):
        found.append(f"Xcode {version} ({build}) is a beta: Apple refuses its builds")
    return found


def output(*command):
    print("$ " + " ".join(command), flush=True)
    text = subprocess.run(command, check=True, capture_output=True, text=True).stdout.strip()
    print(text, flush=True)
    return text


def main(arguments):
    if arguments == ["toolchain"]:
        xcode, sdk = output("xcodebuild", "-version"), output("xcrun", "--sdk", "iphoneos", "--show-sdk-version")
        output("xcode-select", "-p")
        found = toolchain_problems(xcode, sdk)
        for problem in found:
            print(f"::error::{problem}")
        return 1 if found else 0
    if len(arguments) < 2 or arguments[0] != "bundle":
        sys.exit(__doc__)
    failed, target = False, deployment_target(PROJECT.read_text(encoding="utf-8"))
    for path in map(Path, arguments[1:]):
        if path.suffix == ".ipa":
            with tempfile.TemporaryDirectory() as folder, zipfile.ZipFile(path) as archive:
                archive.extractall(folder)
                failed |= check_bundle(Path(folder) / "Payload", target)
        else:
            failed |= check_bundle(path, target)
    print("This build can't be uploaded." if failed else f"The app and every extension are built with the iOS {MINIMUM} SDK or later for iOS {target} and up.")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
