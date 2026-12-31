#!/usr/bin/env python3
"""Tests of check-sdk.py on made-up bundles, so they run anywhere: python3 scripts/test-check-sdk.py"""
import contextlib
import importlib.util
import io
import plistlib
import struct
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("check_sdk", Path(__file__).with_name("check-sdk.py"))
check_sdk = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check_sdk)


def packed(version):
    major, minor, patch = check_sdk.number(version)
    return major << 16 | minor << 8 | patch


def binary(sdk="27.1", minimum="17.0", platform=2):
    other = struct.pack("<II8x", 0x1B, 16)
    build = struct.pack("<6I", 0x32, 24, platform, packed(minimum), packed(sdk), 0)
    return struct.pack("<8I", 0xFEEDFACF, 0x0100000C, 0, 2, 2, len(other + build), 0, 0) + other + build


def fat(*slices):
    header, body, offset = struct.pack(">2I", 0xCAFEBABE, len(slices)), b"", 8 + 20 * len(slices)
    for data in slices:
        header += struct.pack(">5I", 0x0100000C, 0, offset + len(body), len(data), 0)
        body += data
    return header + body


GOOD = {"DTSDKName": "iphoneos27.1", "DTXcode": "2710", "DTXcodeBuild": "27A9275", "MinimumOSVersion": "17.0"}


def write(bundle, data=None, **changes):
    bundle.mkdir(parents=True)
    info = {**GOOD, "CFBundleExecutable": bundle.stem, **changes}
    (bundle / "Info.plist").write_bytes(plistlib.dumps({key: value for key, value in info.items() if value is not None}))
    (bundle / bundle.stem).write_bytes(data or binary())


def run(*arguments):
    text = io.StringIO()
    with contextlib.redirect_stdout(text):
        code = check_sdk.main(list(arguments))
    return code, text.getvalue()


class CheckSDK(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.archive = self.root / "App.xcarchive"
        self.app = self.archive / "Products" / "Applications" / "App.app"

    def test_accepts_an_app_and_extension_made_with_27(self):
        write(self.app)
        write(self.app / "PlugIns" / "Widgets.appex")
        code, text = run("bundle", str(self.archive))
        self.assertEqual(code, 0, text)
        self.assertIn("ok: Widgets.appex", text)

    def test_refuses_the_build_apple_warned_about(self):
        old = {"DTSDKName": "iphoneos26.5", "DTXcode": "2660", "DTXcodeBuild": "17F113"}
        write(self.app, binary("26.5"), **old)
        write(self.app / "PlugIns" / "Widgets.appex", binary("26.5"), **old)
        code, text = run("bundle", str(self.app))
        self.assertEqual(code, 1)
        self.assertEqual(text.count("PROBLEM"), 2)

    def test_one_old_extension_is_enough(self):
        write(self.app)
        write(self.app / "PlugIns" / "Widgets.appex")
        write(self.app / "Extensions" / "Intents.appex", DTSDKName="iphoneos26.5")
        code, text = run("bundle", str(self.app))
        self.assertEqual(code, 1)
        self.assertIn("Intents.appex: DTSDKName is iphoneos26.5", text)

    def test_an_edited_plist_does_not_hide_an_old_binary(self):
        write(self.app, binary("26.5"))
        self.assertIn("linked with SDK 26.5", run("bundle", str(self.app))[1])

    def test_every_slice_counts(self):
        write(self.app, fat(binary(), binary("26.5")))
        self.assertEqual(run("bundle", str(self.app))[0], 1)

    def test_missing_metadata_is_refused(self):
        for key in ("DTSDKName", "DTXcode", "MinimumOSVersion"):
            app = self.root / key / "App.app"
            write(app, **{key: None})
            self.assertEqual(run("bundle", str(app))[0], 1, key)

    def test_the_minimum_ios_version_stays(self):
        write(self.app, binary(minimum="27.0"), MinimumOSVersion="27.0")
        text = run("bundle", str(self.app))[1]
        self.assertIn("MinimumOSVersion is 27.0", text)
        self.assertIn("needs iOS 27.0", text)

    def test_simulator_and_beta_builds_are_refused(self):
        write(self.root / "a" / "App.app", binary(platform=7), DTSDKName="iphonesimulator27.1")
        write(self.root / "b" / "App.app", DTXcodeBuild="27B5028f")
        self.assertEqual(run("bundle", str(self.root / "a" / "App.app"))[0], 1)
        self.assertIn("beta", run("bundle", str(self.root / "b" / "App.app"))[1])

    def test_a_framework_built_by_others_is_listed_only(self):
        write(self.app)
        write(self.app / "Frameworks" / "Ads.framework", binary("27.1", "13.0"), DTSDKName="iphoneos26.2", DTXcode="2620", MinimumOSVersion="13.0")
        code, text = run("bundle", str(self.app))
        self.assertEqual(code, 0, text)
        self.assertIn("listed: Ads.framework: DTSDKName iphoneos26.2", text)

    def test_reads_an_ipa(self):
        write(self.root / "Payload" / "App.app")
        write(self.root / "Payload" / "App.app" / "PlugIns" / "Widgets.appex", DTXcode="2660")
        with zipfile.ZipFile(self.root / "App.ipa", "w") as archive:
            for file in (self.root / "Payload").rglob("*"):
                archive.write(file, file.relative_to(self.root))
        code, text = run("bundle", str(self.root / "App.ipa"))
        self.assertEqual(code, 1)
        self.assertIn("DTXcode is 2660", text)

    def test_an_empty_archive_is_an_error(self):
        self.archive.mkdir()
        with self.assertRaises(SystemExit):
            run("bundle", str(self.archive))

    def test_toolchain(self):
        self.assertEqual(check_sdk.toolchain_problems("Xcode 27.1\nBuild version 27A9275", "27.1"), [])
        self.assertEqual(len(check_sdk.toolchain_problems("Xcode 26.6\nBuild version 17F113", "26.5")), 2)
        self.assertEqual(len(check_sdk.toolchain_problems("Xcode 27.2\nBuild version 27B5028f", "27.2")), 1)

    def test_the_project_still_supports_ios_17(self):
        self.assertEqual(check_sdk.deployment_target(check_sdk.PROJECT.read_text(encoding="utf-8")), "17.0")


if __name__ == "__main__":
    unittest.main()
