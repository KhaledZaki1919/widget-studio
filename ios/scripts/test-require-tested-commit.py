#!/usr/bin/env python3
"""Tests of the upload gate (require-tested-commit.py), without GitHub: python3 test-require-tested-commit.py"""
import importlib.util
import json
import pathlib
import re
import unittest

SPEC = importlib.util.spec_from_file_location("gate", pathlib.Path(__file__).with_name("require-tested-commit.py"))
gate = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(gate)
IOS = pathlib.Path(__file__).resolve().parent.parent
PARTS = json.loads((IOS / "scripts/ios27-parts.json").read_text(encoding="utf-8"))


def full(number=1, **changed):
    jobs = {name: "success" for name in gate.BUILDS | gate.TESTS}
    jobs.update({key: value for key, value in changed.items()})
    return {"number": number, "jobs": jobs, "tests": {name: {"a": "Passed"} for name in gate.TESTS}}


class Gate(unittest.TestCase):
    sdk27 = {name: "success" for name in gate.SDK27}

    def test_a_green_full_run_passes(self):
        self.assertEqual(gate.open_points([full()]), [])

    def test_without_a_full_run_nothing_is_uploaded(self):
        self.assertEqual(gate.open_points([]), ["no full run tested this app code"])

    def test_a_failed_test_counts_until_it_passes(self):
        name = "App and UI tests (ui-pro)"
        run = full(**{name: "failure"})
        run["tests"][name] = {"a": "Passed", "b": "Failed"}
        self.assertIn("b: Failed", gate.open_points([run]))
        later = {"number": 2, "jobs": {name: "success"}, "tests": {name: {"b": "Passed"}}}
        self.assertEqual(gate.open_points([run, later]), [])

    def test_the_ios_27_build_must_have_passed(self):
        self.assertEqual(gate.sdk27_points([self.sdk27]), [])
        self.assertEqual(len(gate.sdk27_points([])), len(gate.SDK27))
        self.assertEqual(gate.sdk27_points([{**self.sdk27, "Tests on iOS 27 (app-suites)": "failure"}]), ["Tests on iOS 27 (app-suites): failure"])

    def test_a_part_without_a_machine_is_no_result(self):
        waiting = {**self.sdk27, "Tests on iOS 27 (app-suites)": "cancelled"}
        self.assertEqual(gate.sdk27_points([waiting]), ["Tests on iOS 27 (app-suites): never finished"])
        self.assertEqual(gate.sdk27_points([self.sdk27, waiting]), [])
        self.assertEqual(gate.sdk27_points([waiting, {"Tests on iOS 27 (app-suites)": "success"}]), [])

    def test_as_a_part_of_the_release_run(self):
        inside = {f"iOS 27 SDK / {name}": "success" for name in gate.SDK27}
        self.assertEqual(gate.sdk27_points([inside]), [])
        self.assertEqual(gate.sdk27_points([inside, {"iOS 27 SDK build": "failure"}]), ["iOS 27 SDK build: failure"])

    def test_each_part_names_what_must_pass(self):
        self.assertEqual(len({part["part"] for part in PARTS}), len(PARTS))
        for part in PARTS:
            chosen = re.findall(r"-only-testing:(\S+)", part["select"])
            self.assertTrue(chosen and part["tests"] >= len(chosen) and part["require"], part["part"])
            for test in chosen:
                if test.count("/") == 2:
                    self.assertIn(test.split("/")[-1], part["require"].split())

    def test_no_test_is_forgotten_on_ios_27(self):
        # These skip themselves, or need the purchases of storekit.yml.
        elsewhere = {"testLiveTestAds", "testArabicScreenshots", "testEnglishScreenshots", "testTemplateSnapshots", "testPaywallInBothLanguages",
                     "testSixthSaveUpgradesAndResumes", "testBuyingProTakesAdsAway", "testRealPickerMultiFromMyWidgets",
                     "testRealPickerSingleFromMyWidgets", "testRealPickerMultiInTheSheet", "testRealPickerSingleInTheSheet", "testRealPickerZip"}
        written = set()
        for folder in ("WidgetStudioTests", "WidgetStudioUITests"):
            for file in (IOS / folder).glob("*.swift"):
                written |= set(re.findall(r"func (test\w+)\(", file.read_text(encoding="utf-8")))
        selected = set(re.findall(r"-only-testing:\w+/\w+/(test\w+)", " ".join(part["select"] for part in PARTS)))
        self.assertEqual(written - selected, elsewhere)
        self.assertEqual(selected - written, set())


if __name__ == "__main__":
    unittest.main()
