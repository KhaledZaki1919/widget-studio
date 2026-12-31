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

## 2. Signing material, least privilege (ADR-041)

CI signs **manually** with a distribution certificate and two profiles you make once, and uploads with an API key that has only the **Developer** role. No Admin key, no cloud signing. Keep every file below in a private folder outside the repo, e.g. `~/Documents/WidgetStudio-signing/` (the repo's `.gitignore` and secret scan reject them anyway).

1. **Identifiers** (developer.apple.com → Certificates, Identifiers & Profiles → Identifiers → `+`):
   - App Groups: `group.com.khaled.widgetstudio`.
   - App IDs → App: `com.khaled.widgetstudio`, capabilities **App Groups** (Configure → the group) and **HealthKit**.
   - App IDs → App: `com.khaled.widgetstudio.widgets`, the same two capabilities.
2. **Distribution certificate:** Xcode → Settings → Apple Accounts → Manage Certificates → `+` → **Apple Distribution**. Then Keychain Access → My Certificates → *Apple Distribution: …* → Export → `dist.p12` with a strong password.
3. **Profiles** (Profiles → `+` → **App Store Connect**): one for `com.khaled.widgetstudio`, one for `com.khaled.widgetstudio.widgets`, both with the certificate from step 2. Download them as `app.mobileprovision` and `widget.mobileprovision`.
4. **API key:** appstoreconnect.apple.com → Users and Access → Integrations → App Store Connect API → Team Keys → `+`, name `CI upload`, access **Developer** → Generate. Download the `.p8` (only possible once); note the **Key ID** and **Issuer ID**.

## 3. Secrets in the `app-store` environment

All eight secrets live in the GitHub environment **app-store** (Settings → Environments), never at repository level. The environment only runs from `main` and waits for the owner's approval, so nothing can read them before you click Approve. `APPLE_TEAM_ID` is already there.

From Terminal (GitHub CLI logged in; the hidden prompts never echo, and the files go straight in without being printed):

```
R=KhaledZaki1919/widget-studio; D=~/Documents/WidgetStudio-signing; E="--env app-store -R $R"
gh secret set ASC_KEY_ID $E                 # paste the Key ID at the prompt
gh secret set ASC_ISSUER_ID $E              # paste the Issuer ID
gh secret set ASC_KEY_P8 $E < "$D"/AuthKey_*.p8
gh secret set DIST_CERT_PASSWORD $E         # type the .p12 password
base64 -i "$D/dist.p12" | gh secret set DIST_CERT_P12 $E
base64 -i "$D/app.mobileprovision" | gh secret set PROFILE_APP $E
base64 -i "$D/widget.mobileprovision" | gh secret set PROFILE_WIDGET $E
gh secret list $E                           # names only, never values
```

If a key or certificate ever leaks: revoke it (App Store Connect → Keys → Revoke; Certificates → Revoke), make a new one and replace the secret.

## 4. App record

1. App Store Connect → Apps → `+` → New App → iOS; name **ستوديو الويدجت** / Widget Studio; primary language Arabic; bundle ID `com.khaled.widgetstudio` (registered in section 2); SKU `widgetstudio`.
2. Later, for review: English localization and the texts in `listing.md`, `privacy-label.md`, `review-notes.md`, `screenshots/`.

## 5. TestFlight build

- The **TestFlight upload** job in `ios.yml` runs with `[testflight]` in the commit message, or a manual run of **iOS** in `ipa` mode. It then **waits for your approval**: Actions → the run → Review deployments → `app-store` → Approve.
- It builds the App Store variant with stable Xcode 27 and the iOS 27 SDK, and stops before signing or uploading if either is older (ADR-067) (developer mode + `WS_APPSTORE`, ADR-040: configurable **Widget Studio** widget per size, Lock Screen and Data widgets, Live Activity, no check or push widget), signs it in a throwaway keychain, uploads it and deletes the signing files. Build numbers: the date and time, like `scripts/appstore.sh`.
- Logs: artifact `testflight-logs` (no secrets in them).
- A manual run in `signcheck` mode asks for the same approval, signs and exports, and **uploads nothing**: the way to check the certificate and the profiles with a new Xcode.
- Then App Store Connect → TestFlight: the build appears after processing (10–30 min) → Internal Testing → add yourself → install it with the **TestFlight** app.
- Delete the Fast Store copy first: a different signature can't share the App Group.
- Publishing stays manual: App Store Connect → the version → Build → Add for Review → Submit.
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
