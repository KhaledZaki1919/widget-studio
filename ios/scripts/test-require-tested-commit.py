#!/usr/bin/env python3
"""Tests of the upload gate (require-tested-commit.py), without GitHub: python3 test-require-tested-commit.py"""
import importlib.util
import pathlib
import unittest

SPEC = importlib.util.spec_from_file_location("gate", pathlib.Path(__file__).with_name("require-tested-commit.py"))
gate = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(gate)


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
        self.assertEqual(gate.sdk27_points([{**self.sdk27, "Tests on iOS 27 (app)": "failure"}]), ["Tests on iOS 27 (app): failure"])

    def test_a_part_without_a_machine_is_no_result(self):
        waiting = {**self.sdk27, "Tests on iOS 27 (app)": "cancelled"}
        self.assertEqual(gate.sdk27_points([waiting]), ["Tests on iOS 27 (app): never finished"])
        self.assertEqual(gate.sdk27_points([self.sdk27, waiting]), [])
        self.assertEqual(gate.sdk27_points([waiting, {"Tests on iOS 27 (app)": "success"}]), [])

    def test_as_a_part_of_the_release_run(self):
        inside = {f"iOS 27 SDK / {name}": "success" for name in gate.SDK27}
        self.assertEqual(gate.sdk27_points([inside]), [])
        self.assertEqual(gate.sdk27_points([inside, {"iOS 27 SDK build": "failure"}]), ["iOS 27 SDK build: failure"])


if __name__ == "__main__":
    unittest.main()
