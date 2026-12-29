#!/usr/bin/env python3
"""Refuses a TestFlight upload of app code whose tests didn't all pass (ADR-056).

    GH_TOKEN=… python3 require-tested-commit.py OWNER/REPO COMMIT      # in a clone with the full history

It looks at the runs of ios.yml on the same app code: the last full run lists every test, and what failed there may have
been run again alone ("repair", or a rerun). The last result of every build and of every single test must be a success.
A change to the app since then, a test that never ran, or a part that ended without a list refuses the upload.
"""
import json
import re
import subprocess
import sys

BUILDS = {"Compile (Simulator)", "Unit tests (WidgetKitCore)", "App Store build (device, unsigned)"}
TESTS = {f"App and UI tests ({part})" for part in ("app", "ui-smoke", "ui-rest", "ui-pro")}
GOOD = {"Passed", "Skipped", "Expected Failure"}
# Everything under ios/ is the app, except the tests and the two scripts that only judge them. The paths start at the top
# of the repository: CI runs this inside ios/, where a plain "ios" matches nothing and every commit would look the same.
APP = [":(top)ios"] + [f":(top,exclude)ios/{path}" for path in (
    "WidgetStudioTests", "WidgetStudioUITests", "WidgetKitCore/Tests",
    "scripts/check-test-results.py", "scripts/require-tested-commit.py")]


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


def main(repository, commit):
    runs = []
    for run in reversed(json.loads(api(f"repos/{repository}/actions/workflows/ios.yml/runs?per_page=40"))["workflow_runs"]):
        if run["status"] != "completed" or not same_app(run["head_sha"], commit):
            continue
        jobs = json.loads(api(f"repos/{repository}/actions/runs/{run['id']}/jobs?per_page=100"))["jobs"]
        tests = {job["name"]: listed(log_of(repository, job["id"]))
                 for job in jobs if job["name"] in TESTS and job["conclusion"] in ("success", "failure")}
        runs.append({"number": run["run_number"], "jobs": {job["name"]: job["conclusion"] for job in jobs}, "tests": tests})
        print(f"Run {run['run_number']} ({run['head_sha'][:7]}), same app code: " +
              (", ".join(f"{name.split('(')[1][:-1]} {len(found)} tests" for name, found in tests.items()) or "no tests"))
    points = open_points(runs)
    for point in points:
        print(f"::error::{point}")
    print(f"Not uploading {commit}." if points else f"Every build and test passed on the app code of {commit}.")
    return 1 if points else 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:3]))
