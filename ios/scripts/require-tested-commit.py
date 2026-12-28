#!/usr/bin/env python3
"""Refuses a TestFlight upload of a commit whose app and UI tests didn't all pass in one run (ADR-056).

    GH_TOKEN=… python3 require-tested-commit.py OWNER/REPO COMMIT

A "repair" run tests only a part of the app, so it never counts.
"""
import json
import subprocess
import sys

REQUIRED = {"Compile (Simulator)", "Unit tests (WidgetKitCore)", "App Store build (device, unsigned)",
            "App and UI tests (app)", "App and UI tests (ui-smoke)", "App and UI tests (ui-rest)", "App and UI tests (ui-pro)"}


def missing(jobs):
    """The required jobs that didn't succeed in one run."""
    return REQUIRED - {job["name"] for job in jobs if job.get("conclusion") == "success"}


def api(path):
    return json.loads(subprocess.run(["gh", "api", path], check=True, capture_output=True, text=True).stdout)


def main(repository, commit):
    runs = api(f"repos/{repository}/actions/workflows/ios.yml/runs?head_sha={commit}&per_page=50")["workflow_runs"]
    for run in runs:
        left = missing(api(f"repos/{repository}/actions/runs/{run['id']}/jobs?per_page=100")["jobs"])
        if not left:
            print(f"Tested in run {run['run_number']}: {run['html_url']}")
            return 0
        print(f"Run {run['run_number']} doesn't count, without success: {', '.join(sorted(left))}")
    print(f"::error::No run tested all of {commit}. Run the workflow in mode full on this commit first.")
    return 1


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:3]))
