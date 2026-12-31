#!/usr/bin/env python3
"""Reads `xcrun simctl list devices available -j` from stdin and prints the UDID of an
iPhone simulator on the newest installed iOS runtime, or on the newest one of the iOS version given (`17`, `26.5`), and
the iPhone with the name given after it."""
import json
import re
import sys

devices = json.load(sys.stdin)["devices"]
wanted = [int(part) for part in sys.argv[1].split(".")] if len(sys.argv) > 1 and sys.argv[1] else []
name = sys.argv[2] if len(sys.argv) > 2 else ""
best = None
for runtime, entries in devices.items():
    match = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not match:
        continue
    version = (int(match.group(1)), int(match.group(2)))
    if list(version[:len(wanted)]) != wanted:
        continue
    for device in entries:
        if device.get("isAvailable") and device["name"].startswith("iPhone") and name in ("", device["name"]):
            if best is None or version > best[0]:
                best = (version, device["udid"], device["name"])
if best is None:
    sys.exit(f"No available iPhone simulator found: {' '.join(sys.argv[1:]) or 'any'}")
print(f"Using {best[2]} (iOS {best[0][0]}.{best[0][1]})", file=sys.stderr)
print(best[1])
