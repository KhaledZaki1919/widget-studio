#!/usr/bin/env python3
"""Refuses a TestFlight upload of app code whose tests didn't all pass (ADR-056).

    GH_TOKEN=… python3 require-tested-commit.py OWNER/REPO COMMIT      # in a clone with the full history

It looks at the runs of ios.yml on the same app code: the last full run lists every test, and what failed there may have
been run again alone ("repair", or a rerun). The last result of every build and of every single test must be a success.
A change to the app since then, a test that never ran, or a part that ended without a list refuses the upload.

The upload is made with the iOS 27 SDK (ADR-067), so the same app code must also have passed "iOS 27 SDK" (xcode27.yml, or
as a part of ios.yml): the build, and the same build on iOS 26.5 and 17.5. A failed test on iOS 27 itself refuses the upload
too. GitHub's iOS 27 machines often freeze or never come: what ran on none of them is named in a warning, never counted as
passed, and the owner reads it before approving.
"""
import json
import pathlib
import re
import subprocess
import sys

BUILDS = {"Compile (Simulator)", "Unit tests (WidgetKitCore)", "App Store build (device, unsigned)"}
PARTS = ("app", "ui-smoke", "ui-rest", "ui-editor", "ui-pro")
TESTS = {f"App and UI tests ({part})" for part in PARTS}
# The small parts that xcode27.yml runs.
PARTS27 = [part["part"] for part in json.loads(pathlib.Path(__file__).with_name("ios27-parts.json").read_text(encoding="utf-8"))]
SDK27 = {"iOS 27 SDK build"} | {f"The iOS 27 SDK build on iOS {version} (ui-smoke)" for version in ("26.5", "17.5")}
ON27 = {f"Tests on iOS 27 ({part})" for part in PARTS27}
GOOD = {"Passed", "Skipped", "Expected Failure"}
# Everything under ios/ is the app, except the tests and the scripts that only run or judge them. The paths start at the top
# of the repository: CI runs this inside ios/, where a plain "ios" matches nothing and every commit would look the same.
APP = [":(top)ios"] + [f":(top,exclude)ios/{path}" for path in (
    "WidgetStudioTests", "WidgetStudioUITests", "WidgetKitCore/Tests",
    "scripts/check-test-results.py", "scripts/require-tested-commit.py", "scripts/check-sdk.py", "scripts/simulator-tests.sh", "scripts/warm-simulator.sh", "scripts/ios27-parts.json",
    "scripts/pick-simulator.py", "scripts/test-check-sdk.py", "scripts/test-require-tested-commit.py")]


def listed(log):
    """The tests in a job's log, as check-test-results.py prints them. A name that failed once in it counts as failed."""
    found = {}
    for result, name in re.findall(r"^(?:\S+Z)?  ? ?(Passed|Failed|Skipped|Expected Failure): (.+?)\s*$", log, re.MULTILINE):
        if found.get(name) in GOOD | {None}:
            found[name] = result
    return found


def open_points(runs):
    """What still speaks against the upload. `runs`, oldest first: {"number", "jobs": {name: conclusion}, "tests": {job: {test: result}}}."""
    full = [index for index, run in enumerate(runs) if BUILDS | TESTS <= set(run["jobs"])]
    if not full:
        return ["no full run tested this app code"]
    since, points = runs[full[-1]:], []
    for name in sorted(BUILDS | TESTS):
        ends = [run["jobs"][name] for run in since if run["jobs"].get(name) not in (None, "skipped", "cancelled")]
        if not ends or ends[-1] != "success":
            points.append(f"{name}: {ends[-1] if ends else 'never finished'}")
    for name in sorted(TESTS):
        first = since[0]["tests"].get(name, {})
        if not first or (since[0]["jobs"][name] != "success" and all(result in GOOD for result in first.values())):
            points.append(f"{name}: run {since[0]['number']} ended without a complete list")
        last = {}
        for run in since:
            last.update(run["tests"].get(name, {}))
        points += [f"{test}: {result}" for test, result in sorted(last.items()) if result not in GOOD]
    return points


def sdk27_points(runs):
    """What speaks against the upload, and what nobody could test. `runs`, oldest first: {"jobs": {name: conclusion}, "tests": {job: {test: result}}}.
    The build and the older iOS versions must have passed. On iOS 27 itself a failed test speaks against it until it passes;
    a part whose machine froze or never came is no pass: it is named for the owner, who decides."""
    def ends(name):
        # As a part of ios.yml the names start with the name of the workflow.
        return [run["jobs"][key] for run in runs for key in (name, f"iOS 27 SDK / {name}") if run["jobs"].get(key) not in (None, "skipped", "cancelled")]
    points, untested = [], []
    for name in sorted(SDK27):
        if not ends(name) or ends(name)[-1] != "success":
            points.append(f"{name}: {ends(name)[-1] if ends(name) else 'never finished'}")
    for name in sorted(ON27):
        last = {}
        for run in runs:
            for key in (name, f"iOS 27 SDK / {name}"):
                last.update(run["tests"].get(key, {}))
        points += [f"{test} on iOS 27: {result}" for test, result in sorted(last.items()) if result not in GOOD]
        if "success" not in ends(name):
            untested.append(f"{name}: not completely tested ({sum(result in GOOD for result in last.values())} tests passed)")
    return points, untested


def api(path, *flags):
    return subprocess.run(["gh", "api", *flags, path], check=True, capture_output=True, text=True).stdout


def log_of(repository, job):
    """Empty when it can't be read, which then counts as no list of tests. Newer versions of gh refuse a log with color
    codes without the flag, older ones don't know it."""
    for flags in (["--allow-escape-sequences"], []):
        try:
            return api(f"repos/{repository}/actions/jobs/{job}/logs", *flags)
        except subprocess.CalledProcessError as error:
            reason = error.stderr.strip()[:300]
    print(f"No log of job {job}: {reason}")
    return ""


def same_app(one, other):
    return subprocess.run(["git", "diff", "--quiet", one, other, "--", *APP], stderr=subprocess.DEVNULL).returncode == 0


def jobs_of(repository, run):
    return json.loads(api(f"repos/{repository}/actions/runs/{run['id']}/jobs?per_page=100"))["jobs"]


def entry_of(repository, run):
    """A run with the conclusion of each job, and the tests of those that ran any."""
    jobs = jobs_of(repository, run)
    with_tests = [job for job in jobs if job["conclusion"] in ("success", "failure") and job["name"].removeprefix("iOS 27 SDK / ") in TESTS | ON27]
    return {"number": run["run_number"], "jobs": {job["name"]: job["conclusion"] for job in jobs},
            "tests": {job["name"]: listed(log_of(repository, job["id"])) for job in with_tests}}


def tests_in(entry):
    return ", ".join(f"{name.split('(')[1][:-1]} {len(found)} tests" for name, found in entry["tests"].items()) or "no tests"


def main(repository, commit):
    runs, made27 = [], []
    for run in reversed(json.loads(api(f"repos/{repository}/actions/workflows/ios.yml/runs?per_page=40"))["workflow_runs"]):
        if run["status"] != "completed" or not same_app(run["head_sha"], commit):
            continue
        entry = entry_of(repository, run)
        made27.append((run["run_started_at"], entry))
        runs.append(entry)
        print(f"Run {run['run_number']} ({run['head_sha'][:7]}), same app code: " + tests_in(entry))
    for run in json.loads(api(f"repos/{repository}/actions/workflows/xcode27.yml/runs?per_page=30"))["workflow_runs"]:
        if run["status"] == "completed" and same_app(run["head_sha"], commit):
            made27.append((run["run_started_at"], entry_of(repository, run)))
            print(f"iOS 27 SDK run {run['run_number']} ({run['head_sha'][:7]}), same app code: " + tests_in(made27[-1][1]))
    points27, untested = sdk27_points([entry for _, entry in sorted(made27, key=lambda item: item[0])])
    points = open_points(runs) + points27
    for name in untested:
        print(f"::warning::{name}")
    for point in points:
        print(f"::error::{point}")
    print(f"Not uploading {commit}." if points else f"Every build and test that had to pass did, on the app code of {commit}."
          + (f" Not tested on iOS 27: {len(untested)} of {len(ON27)} parts." if untested else ""))
    return 1 if points else 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:3]))
