# App Privacy ("nutrition label") answers (M6)

These answers match `PrivacyInfo.xcprivacy` in the app and the widget extension and the public [privacy policy](https://khaledzaki1919.github.io/widget-studio/privacy.html).

## Does the app collect data?

**Yes.** The first table is for the app's own features: **App Functionality** only, **not linked**, **not used for tracking**. The second is for ads (ADR-054). Enter both from the first version that contains the ads SDK, even while ads are switched off: the owner can turn them on without a release.

Apple defines "collect" as sending data off the device so that the developer *or third-party partners* can access it longer than needed to serve the request. We never receive any data, but two features send data to third parties that may keep it under their own terms, so we declare them conservatively:

| Data type | Why it leaves the device | Linked to user | Tracking | Purpose |
|---|---|---|---|---|
| **Location → Coarse Location** | Weather: coordinates rounded to ~1 km go to MET Norway (no identifier). | No | No | App Functionality |
| **User Content → Photos or Videos** | Create from image (optional): the picked image, downscaled and without metadata, goes to the AI provider the user chose, with the user's own key, after consent. | No | No | App Functionality |
| **Diagnostics → Other Diagnostic Data** | Remote configuration (ADR-053), only in builds with `GoogleService-Info.plist`: the app asks Firebase for its settings. Google receives a random installation id, the app and iOS version, language and country. No design, health data, photo or purchase is sent. | No | No | App Functionality |

The third row follows the privacy manifest inside Firebase Remote Config 13.3.0, which declares this type (with purpose Analytics). Compare with Firebase's own page on App Store data disclosure before submitting.

### Ads: Google Mobile Ads SDK 13.13.0

Read from the built app on 2026-12-28 (`ios/scripts/release-report.py`, artifact `release-report` of every CI run), which joins the privacy manifests of all SDKs like Xcode's Privacy Report. Compare with [Google's disclosure page](https://developers.google.com/admob/ios/privacy/data-disclosure) before submitting; the answers are the owner's responsibility.

| Data type | What it is | Linked to user | Tracking | Purposes |
|---|---|---|---|---|
| **Identifiers → Device ID** | The advertising identifier, only after the user allows tracking, or an app-bound identifier | Yes | **Yes** | Third-Party Advertising, Developer's Advertising or Marketing, Analytics |
| **Location → Coarse Location** | Derived by Google from the IP address. Collection through the location permission is switched off | Yes | No | the three above, App Functionality |
| **Usage Data → Product Interaction** | App launches, taps, views of ads | Yes | No | the three above, App Functionality |
| **Usage Data → Advertising Data** | Ads the user saw | Yes | No | the three above |
| **Diagnostics → Crash Data** | Of the SDK | No | No | Analytics |
| **Diagnostics → Performance Data, Other Diagnostic Data** | Of the SDKs | No | No | the three above, App Functionality |

App Store Connect has one entry per data type. Coarse Location and Other Diagnostic Data are in both tables: enter the wider answer, the one here.

## Data not collected

- **Camera**: scans a design's QR code (nothing is kept), or takes a photo when a camera tap can't open the Camera app (saved to the user's library). Never transmitted.
- **Purchases**: handled by Apple. The app checks StoreKit's transactions on the device and sends them nowhere (ADR-048).
- **Health & Fitness** (steps, sleep, heart rate, activity): read on the device through HealthKit, shown in widgets, never transmitted.
- **Precise Location**: never sent (only the rounded value above). Prayer times and the Qibla are calculated on the device.
- **Contact info, purchases, browsing history, search history, financial info, sensitive info, contacts, messages, audio**: none. There is no account and no analytics SDK of ours. The Firebase installation id is only used to deliver settings.
- **User Content → Other**: the optional extra instructions typed for Create from image, a widget described in words, and for a change by words the design's texts and layout (never counts, days, links or the photo, ADR-061) go to the same AI provider as the photo; they are short design wishes, covered by the same disclosure if Apple asks (declare "Other User Content", same answers as Photos, if the reviewer requests it).

## Tracking

**Yes, for ads** (Device ID), and only after iOS's own question was answered with Allow; otherwise ads are requested without personalization.

`NSPrivacyTracking` in the app's own manifest stays `false` because the app's own code tracks nothing; the ads SDK brings its own manifest. After the first archive, check the two together: Xcode → Organizer → the archive → Generate Privacy Report.

## Required-reason APIs (privacy manifest)

| API category | Reason | Where |
|---|---|---|
| `NSPrivacyAccessedAPICategoryUserDefaults` | `CA92.1` — read/write the app's own settings | AI settings, onboarding flag, diagnostics (app); shared package code compiled into the widget too |

No file-timestamp, system-boot-time, disk-space or active-keyboard APIs are used (checked with a code search on 2026-10-28; `os_proc_available_memory` is not a required-reason API and only feeds the debug-only widget log).

## Third parties

| Service | What it receives | Their terms |
|---|---|---|
| Google Firebase (Remote Config, Firestore) | Installation id, app and iOS version, language, country; the names of the template files it downloads | https://firebase.google.com/support/privacy |
| Google AdMob and its consent SDK (free version, only while ads are on) | IP address, device or app identifiers, ad interactions, crash and performance data | https://policies.google.com/technologies/partner-sites |
| MET Norway | Rounded coordinates | https://api.met.no/doc/TermsOfService |
| Google Gemini / NVIDIA / Groq / OpenRouter / Anthropic / OpenAI / a server the user enters (user's choice, optional) | The picked image, the prompt, the user's own API key | The provider's own privacy policy |
