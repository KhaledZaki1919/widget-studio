#!/usr/bin/env python3
"""Checks a built App Store app and joins its privacy manifests (ADR-055).

    python3 scripts/release-report.py path/to/WidgetStudio.app [report.md]

Xcode's own Privacy Report is made only in the Organizer window; this reads the same PrivacyInfo.xcprivacy files from the
built app. Fails when something required is missing, or when Google's code got into the widget extension.
"""
import plistlib
import re
import sys
from pathlib import Path

APP_ID = "ca-app-pub-4121949232531243~5885091223"
UNITS = [
    "ca-app-pub-4121949232531243/6240314448", "ca-app-pub-4121949232531243/9963937036", "ca-app-pub-4121949232531243/2085447011",
    "ca-app-pub-3940256099942544/3986624511", "ca-app-pub-3940256099942544/1712485313", "ca-app-pub-3940256099942544/4411468910",
]
PREFIX = re.compile(r"^NSPrivacy(CollectedDataTypePurpose|CollectedDataType|AccessedAPICategory)")

app = Path(sys.argv[1])
problems, out = [], []


def check(ok, text):
    out.append(f"- {'ok' if ok else 'PROBLEM'}: {text}")
    if not ok:
        problems.append(text)


def load(path):
    return plistlib.loads(path.read_bytes())


def short(name):
    return PREFIX.sub("", name)


info = load(app / "Info.plist")
extensions = sorted((app / "PlugIns").glob("*.appex"))
binaries = {bundle: (bundle / load(bundle / "Info.plist")["CFBundleExecutable"]).read_bytes() for bundle in [app, *extensions]}

out.append(f"# Release report: {info['CFBundleIdentifier']} {info['CFBundleShortVersionString']} ({info['CFBundleVersion']})\n")
check(info.get("GADApplicationIdentifier") == APP_ID, "AdMob app ID in Info.plist")
for bundle in [app, *extensions]:
    check(load(bundle / "Info.plist").get("UIDeviceFamily") == [1], f"{bundle.name} is for iPhone only (ADR-057)")
firebase = app / "GoogleService-Info.plist"
check(firebase.exists() and load(firebase).get("BUNDLE_ID") == info["CFBundleIdentifier"], "Firebase file for this app")
identifiers = [item["SKAdNetworkIdentifier"] for item in info.get("SKAdNetworkItems", [])]
check(len(identifiers) == len(set(identifiers)) >= 50 and "cstr6suwn9.skadnetwork" in identifiers, f"SKAdNetwork IDs: {len(identifiers)}, none twice, Google's included")
check(bool(info.get("NSUserTrackingUsageDescription")), "tracking question has a text")
for language in ("ar", "en"):
    strings = app / f"{language}.lproj" / "InfoPlist.strings"
    check(strings.exists() and bool(load(strings).get("NSUserTrackingUsageDescription")), f"tracking text in {language}")
for unit in UNITS:
    check(unit.encode() in binaries[app], f"ad unit {unit}")
check(len(extensions) == 1, f"extensions: {', '.join(e.name for e in extensions)}")
for extension in extensions:
    # The unit IDs are plain text in the shared package; what must stay out is code that could use them.
    for word in (b"GADMobileAds", b"GoogleMobileAds", b"UMPConsent", b"UserMessagingPlatform", b"FIRApp", b"FirebaseRemoteConfig"):
        check(word not in binaries[extension], f"{extension.name} has no {word.decode()}")
    check(not (extension / "Frameworks").exists(), f"{extension.name} brings no framework")
    check((extension / "PrivacyInfo.xcprivacy").exists(), f"{extension.name} has its privacy manifest")

manifests = {str(path.parent.relative_to(app)): load(path) for path in sorted(app.rglob("PrivacyInfo.xcprivacy"))}
names = " ".join(manifests)
check("." in manifests, "the app has its privacy manifest")
for word in ("GoogleMobileAds", "UserMessagingPlatform", "FirebaseRemoteConfig", "FirebaseInstallations"):
    check(word in names, f"privacy manifest of {word}")

out.append("\n## Privacy manifests\n\n| Bundle | Tracking | Tracking domains | Required-reason APIs |\n|---|---|---|---|")
collected = {}
for name, manifest in manifests.items():
    apis = "; ".join(f"{short(a['NSPrivacyAccessedAPIType'])} {', '.join(a.get('NSPrivacyAccessedAPITypeReasons', []))}" for a in manifest.get("NSPrivacyAccessedAPITypes", []))
    out.append(f"| {'app' if name == '.' else name} | {manifest.get('NSPrivacyTracking', False)} | {', '.join(manifest.get('NSPrivacyTrackingDomains', [])) or '-'} | {apis or '-'} |")
    for item in manifest.get("NSPrivacyCollectedDataTypes", []):
        entry = collected.setdefault(short(item["NSPrivacyCollectedDataType"]), {"linked": False, "tracking": False, "purposes": set(), "from": set()})
        entry["linked"] |= item.get("NSPrivacyCollectedDataTypeLinked", False)
        entry["tracking"] |= item.get("NSPrivacyCollectedDataTypeTracking", False)
        entry["purposes"] |= {short(p) for p in item.get("NSPrivacyCollectedDataTypePurposes", [])}
        entry["from"].add("app" if name == "." else name)

out.append("\n## Collected data, joined\n\n| Data | Linked | Tracking | Purposes | Declared by |\n|---|---|---|---|---|")
for name, entry in sorted(collected.items()):
    out.append(f"| {name} | {entry['linked']} | {entry['tracking']} | {', '.join(sorted(entry['purposes']))} | {', '.join(sorted(entry['from']))} |")

text = "\n".join(out) + "\n"
print(text)
if len(sys.argv) > 2:
    Path(sys.argv[2]).write_text(text, encoding="utf-8")
if problems:
    sys.exit("Problems: " + "; ".join(problems))
