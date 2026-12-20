# When you buy the Apple Developer account

Everything to do, in order, once the Apple Developer Program membership is active ($99/year, enroll as an individual at https://developer.apple.com/programs/enroll/). Until then the app keeps running in **store mode** from Fast Store (ADR-014).

## 0. First thing to test: "My widget" picker (M6 item 10)

Do this on the first account-signed build (section 6), before anything else:

1. Delete the Fast Store copy of the app first (a different signature can't share the App Group).
2. Open the app, save two designs: one from a template (Customize → Save) and one from **Create from image**.
3. Home Screen: touch and hold → Edit → Add Widget → **Widget Studio** → pick the small **Widget Studio** widget → Add Widget.
4. The placed widget must say **"Choose a design"** — it must **not** show a design on its own.
5. Touch and hold the widget → **Edit Widget** → **Design**: the list starts with **My widgets** (both saved designs, including the AI-made one), then the templates by category.
6. Type in the search field (e.g. part of a design's name, or "ساعة"): the list filters in both languages.
7. Pick the AI-made design → the widget shows it. Change **Appearance** to Light, then Dark: the widget follows.
8. Delete that design in the app → the widget says the design was deleted and to pick another one.
9. Repeat 3–7 for the medium and large sizes (a small design also appears in larger sizes).

The listing logic is unit-tested (`WidgetPickerTests`: saved designs from SharedStore first, search, nothing chosen automatically); this checks the system side.

## 1. Account basics (done 2026-12-20: the owner has the membership)

- Note your **Team ID**: developer.apple.com → Account → Membership details (10 letters and digits).

## 2. App Store Connect API key (replaces certificates and profiles, ADR-038)

CI signs with Apple's **automatic cloud signing**: Xcode creates the certificate, registers the App IDs, the App Group and HealthKit, and makes the profiles by itself. You only make one key.

1. appstoreconnect.apple.com → **Users and Access** → **Integrations** → **App Store Connect API** → Team Keys → `+`.
2. Name `CI`, access **Admin** (cloud signing needs Admin) → Generate.
3. Download the `.p8` file (only possible once) and note the **Key ID** and the **Issuer ID** shown above the list.

## 3. Repository secrets

GitHub → the repository → Settings → Secrets and variables → Actions → New repository secret:

| Secret | Value |
|---|---|
| `APPLE_TEAM_ID` | Team ID |
| `ASC_KEY_ID` | Key ID |
| `ASC_ISSUER_ID` | Issuer ID |
| `ASC_KEY_P8` | open the `.p8` in Notepad and paste all of it, BEGIN and END lines included |

Never commit the `.p8`; keep it with your other private files.

## 4. App record

1. App Store Connect → Apps → `+` → New App → iOS; name **ستوديو الويدجت** / Widget Studio; primary language Arabic; bundle ID `com.khaled.widgetstudio`; SKU `widgetstudio`.
2. If the bundle ID is not in the list yet, run the TestFlight job once (section 5): its archive step registers the IDs, the upload then fails because the record is missing. Create the record and run it again.
3. Later, for review: English localization and the texts in `listing.md`, `privacy-label.md`, `review-notes.md`, `screenshots/`.

## 5. TestFlight build

- The **TestFlight** job in `ios.yml` runs with `[ipa]` or `[testflight]` in the commit message, or a manual run of **iOS** in `ipa` mode. It builds the App Store variant with Xcode 27 (developer mode + `WS_APPSTORE`, ADR-040: configurable **Widget Studio** widget per size, Lock Screen and Data widgets, Live Activity, no check or push widget), signs it and uploads it. This is also the way to upload from a Mac whose Xcode lacks the iOS platform component. Build numbers start at 1001.
- Logs: artifact `testflight-logs`.
- Then App Store Connect → TestFlight: the build appears after processing (10–30 min) → Internal Testing → add yourself → install it with the **TestFlight** app.
- Delete the Fast Store copy first: a different signature can't share the App Group.
- The unsigned store-mode IPA for Fast Store is still built with `[ipa]` as a fallback.

## 6. What changes with the account

- **App Group works**: the app and the widget share designs, photos and settings (Diagnostics → App Group: Shared ✓).
- **Configurable widget**: one Widget Studio widget per size; Edit Widget picks any saved design or template, and it draws that design's layout for the size (ADR-037).
- The 41 fixed template widgets stay in the Fast Store build only (ADR-021).

## 7. Push updates and the App Store (later)

- Widget push updates: see the last section.
- Before App Store review, remove the check widget from the developer-mode bundle (ADR-021).

## 8. Export compliance

The app uses only Apple's HTTPS (`ITSAppUsesNonExemptEncryption` is `false`), so TestFlight asks nothing.

## 9. What to test on the TestFlight build

1. **My widget picker** — section 0, first.
2. **Diagnostics** (long-press the version) → App Group: **Shared ✓**, signed team = your Team ID, HealthKit granted for app and widget.
3. **Settings reach the widget** (they couldn't on Fast Store, ADR-016): change the temperature unit, prayer method, step goal, clock format, and edit the dhikr list → widgets update within a minute (or after Edit Widget → Done).
4. **Live data in the widget:** weather, prayer times, steps and sleep, battery.
5. **Interactive buttons:** tasbeeh +1 / next / reset, stopwatch start/stop.
6. **Shortcut tiles:** setup screen, then the Shortcut runs; a misspelled name brings back setup.
7. **Saved photos** appear in widgets (App Group images).
8. **Arabic and English**, light and dark, small/medium/large.
9. Then submit for review from App Store Connect.

## WidgetKit push updates (ADR-030)

Developer mode builds with Xcode 27 (`WS_EXTRA_CONDITIONS="WS_XL27 WS_DEVELOPER"`) give the large configurable widget a push handler (`LargePushPickWidget`, kind `WidgetStudio.pick.push`, `WidgetPushTokens` in `DeveloperWidgets.swift`, iOS 26+, listed next to the plain large one). A server that holds the token can then make that widget reload at once, outside the daily reload budget. It can't work on the Fast Store install: the store re-signs without the push entitlement.

To turn it on with your own account:
1. In the Apple Developer portal, enable Push Notifications for the app ID and the widget extension's ID, and create an APNs key (.p8).
2. In `ios/project.yml`, add `aps-environment` (`development`, later `production`) to both targets' entitlements.
3. Build developer mode with Xcode 27 and sign with your account (not the unsigned IPA job).
4. Place the large configurable widget. Its token appears in Diagnostics → Widget reloads ("push") and in the app cache file `widgetPushToken`.
5. Send an APNs request to that token with `apns-push-type: widgets` and topic `<app bundle id>.push-type.widgets`, body `{"aps": {"content-changed": true}}`. The widget reloads within seconds.

Apple still rate-limits widget pushes per day; use them for changes the timeline can't predict (a price, a shared task), not for clocks.
