#!/usr/bin/env python3
"""Refuses a TestFlight upload of app code whose tests didn't all pass (ADR-056).

    GH_TOKEN=… python3 require-tested-commit.py OWNER/REPO COMMIT      # in a clone with the full history

It looks at the runs of ios.yml on the same app code: the last full run lists every test, and what failed there may have
been run again alone ("repair", or a rerun). The last result of every build and of every single test must be a success.
A change to the app since then, a test that never ran, or a part that ended without a list refuses the upload.

The upload is made with the iOS 27 SDK (ADR-067), so the same app code must also have passed "iOS 27 SDK" (xcode27.yml, or
as a part of ios.yml): its build and each of its test parts, in the last run of each.
"""
import json
import re
import subprocess
import sys

BUILDS = {"Compile (Simulator)", "Unit tests (WidgetKitCore)", "App Store build (device, unsigned)"}
PARTS = ("app", "ui-smoke", "ui-rest", "ui-editor", "ui-pro")
TESTS = {f"App and UI tests ({part})" for part in PARTS}
# The small parts of xcode27.yml; test-require-tested-commit.py compares the two lists.
PARTS27 = (
    "app-suites", "app-specs", "app-templates", "ui-library", "ui-save", "ui-mywidgets", "ui-settings",
    "ui-start", "ui-create", "ui-live", "ui-tracker", "ui-ads-gallery", "ui-ads-between", "ui-ads-reward",
    "ui-pro-plans", "ui-pro-ends", "ui-pro-share",
)
SDK27 = {"iOS 27 SDK build"} | {f"Tests on iOS 27 ({part})" for part in PARTS27}
GOOD = {"Passed", "Skipped", "Expected Failure"}
# Everything under ios/ is the app, except the tests and the scripts that only run or judge them. The paths start at the top
# of the repository: CI runs this inside ios/, where a plain "ios" matches nothing and every commit would look the same.
APP = [":(top)ios"] + [f":(top,exclude)ios/{path}" for path in (
    "WidgetStudioTests", "WidgetStudioUITests", "WidgetKitCore/Tests",
    "scripts/check-test-results.py", "scripts/require-tested-commit.py", "scripts/check-sdk.py", "scripts/simulator-tests.sh", "scripts/warm-simulator.sh",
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
    """`runs`, oldest first: {job name: conclusion}. A part GitHub had no machine for ("cancelled") is no result."""
    points = []
    for name in sorted(SDK27):
        # As a part of ios.yml the names start with the name of the workflow.
        ends = [jobs[key] for jobs in runs for key in (name, f"iOS 27 SDK / {name}") if jobs.get(key) not in (None, "skipped", "cancelled")]
        if not ends or ends[-1] != "success":
            points.append(f"{name}: {ends[-1] if ends else 'never finished'}")
    return points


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


def main(repository, commit):
    runs, made27 = [], []
    for run in reversed(json.loads(api(f"repos/{repository}/actions/workflows/ios.yml/runs?per_page=40"))["workflow_runs"]):
        if run["status"] != "completed" or not same_app(run["head_sha"], commit):
            continue
        jobs = jobs_of(repository, run)
        made27.append((run["run_started_at"], {job["name"]: job["conclusion"] for job in jobs}))
        tests = {job["name"]: listed(log_of(repository, job["id"]))
                 for job in jobs if job["name"] in TESTS and job["conclusion"] in ("success", "failure")}
        runs.append({"number": run["run_number"], "jobs": {job["name"]: job["conclusion"] for job in jobs}, "tests": tests})
        print(f"Run {run['run_number']} ({run['head_sha'][:7]}), same app code: " +
              (", ".join(f"{name.split('(')[1][:-1]} {len(found)} tests" for name, found in tests.items()) or "no tests"))
    for run in json.loads(api(f"repos/{repository}/actions/workflows/xcode27.yml/runs?per_page=30"))["workflow_runs"]:
        if run["status"] == "completed" and same_app(run["head_sha"], commit):
            made27.append((run["run_started_at"], {job["name"]: job["conclusion"] for job in jobs_of(repository, run)}))
            print(f"iOS 27 SDK run {run['run_number']} ({run['head_sha'][:7]}), same app code")
    points = open_points(runs) + sdk27_points([jobs for _, jobs in sorted(made27, key=lambda item: item[0])])
    for point in points:
        print(f"::error::{point}")
    print(f"Not uploading {commit}." if points else f"Every build and test passed on the app code of {commit}.")
    return 1 if points else 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:3]))
