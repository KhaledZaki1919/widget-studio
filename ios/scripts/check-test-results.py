#!/usr/bin/env python3
"""Checks what a test run really did, from xcresulttool's JSON (ADR-056).

    xcrun xcresulttool get test-results summary --path R.xcresult --compact > summary.json
    xcrun xcresulttool get test-results tests   --path R.xcresult --compact > tests.json
    python3 check-test-results.py summary.json tests.json MINIMUM [REQUIRED_TEST ...]

Fails when a test failed, when fewer than MINIMUM tests ran and passed, or when a REQUIRED_TEST isn't among the passed
ones. A name listed but not run ("disabled") therefore never counts, and neither does a run of zero tests.
"""
import json
import sys


def plain(name):
    """`aTest()`, `-[Suite aTest]` and `Suite/aTest()` all name the test `aTest`."""
    return name.split("/")[-1].split(" ")[-1].rstrip("]").split("(")[0]


def cases(nodes):
    for node in nodes:
        if node.get("nodeType") == "Test Case":
            yield plain(node.get("name") or node.get("nodeIdentifier") or ""), node.get("result", "unknown")
        else:
            yield from cases(node.get("children", []))


def problems(summary, tests, minimum, required):
    found = []
    ran = list(cases(tests.get("testNodes", [])))
    passed = {name for name, result in ran if result in ("Passed", "Expected Failure")}
    if summary["failedTests"]:
        found.append(f"{summary['failedTests']} failed")
    if summary["passedTests"] < minimum:
        found.append(f"only {summary['passedTests']} passed, expected at least {minimum}")
    for name in required:
        if plain(name) not in passed:
            results = sorted({result for other, result in ran if other == plain(name)})
            found.append(f"{name} didn't pass ({', '.join(results) or 'it never ran'})")
    return found


def main(arguments):
    summary, tests = (json.load(open(path)) for path in arguments[:2])
    print(f"Tests: {summary['passedTests']} passed, {summary['failedTests']} failed, {summary['skippedTests']} skipped "
          f"of {summary['totalTestCount']}")
    for name, result in cases(tests.get("testNodes", [])):
        print(f"  {result}: {name}")
    for failure in summary.get("testFailures", []):
        print(f"FAILED {failure.get('testIdentifierString', failure.get('testName'))}: {failure.get('failureText')}")
    found = problems(summary, tests, int(arguments[2]), arguments[3:])
    for problem in found:
        print(f"::error::{problem}")
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
