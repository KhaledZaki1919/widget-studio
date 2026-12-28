# App Privacy ("nutrition label") answers (M6)

These answers match `PrivacyInfo.xcprivacy` in the app and the widget extension and the public [privacy policy](https://khaledzaki1919.github.io/widget-studio/privacy.html).

## Does the app collect data?

**Yes**, three types, all for **App Functionality** only, **not linked** to the user's identity, **not used for tracking**.

Apple defines "collect" as sending data off the device so that the developer *or third-party partners* can access it longer than needed to serve the request. We never receive any data, but two features send data to third parties that may keep it under their own terms, so we declare them conservatively:

| Data type | Why it leaves the device | Linked to user | Tracking | Purpose |
|---|---|---|---|---|
| **Location → Coarse Location** | Weather: coordinates rounded to ~1 km go to MET Norway (no identifier). | No | No | App Functionality |
| **User Content → Photos or Videos** | Create from image (optional): the picked image, downscaled and without metadata, goes to the AI provider the user chose, with the user's own key, after consent. | No | No | App Functionality |
| **Diagnostics → Other Diagnostic Data** | Remote configuration (ADR-053), only in builds with `GoogleService-Info.plist`: the app asks Firebase for its settings. Google receives a random installation id, the app and iOS version, language and country. No design, health data, photo or purchase is sent. | No | No | App Functionality |

The third row follows the privacy manifest inside Firebase Remote Config 13.3.0, which declares this type (with purpose Analytics). Compare with Firebase's own page on App Store data disclosure before submitting.

## Data not collected

- **Camera**: scans a design's QR code (nothing is kept), or takes a photo when a camera tap can't open the Camera app (saved to the user's library). Never transmitted.
- **Purchases**: handled by Apple. The app checks StoreKit's transactions on the device and sends them nowhere (ADR-048).
- **Health & Fitness** (steps, sleep, heart rate, activity): read on the device through HealthKit, shown in widgets, never transmitted.
- **Precise Location**: never sent (only the rounded value above). Prayer times and the Qibla are calculated on the device.
- **Contact info, identifiers, usage data, purchases, browsing history, search history, financial info, sensitive info, contacts, messages, audio**: none. There is no account, no analytics SDK, no crash reporter, no ads. The Firebase installation id is only used to deliver settings.
- **User Content → Other**: the optional extra instructions typed for Create from image go to the same AI provider as the photo; they are short design wishes, covered by the same disclosure if Apple asks (declare "Other User Content", same answers as Photos, if the reviewer requests it).

## Tracking

**No.** `NSPrivacyTracking` is `false`, no tracking domains.

## Required-reason APIs (privacy manifest)

| API category | Reason | Where |
|---|---|---|
| `NSPrivacyAccessedAPICategoryUserDefaults` | `CA92.1` — read/write the app's own settings | AI settings, onboarding flag, diagnostics (app); shared package code compiled into the widget too |

No file-timestamp, system-boot-time, disk-space or active-keyboard APIs are used (checked with a code search on 2026-10-28; `os_proc_available_memory` is not a required-reason API and only feeds the debug-only widget log).

## Third parties

| Service | What it receives | Their terms |
|---|---|---|
| Google Firebase (Remote Config, Firestore) | Installation id, app and iOS version, language, country; the names of the template files it downloads | https://firebase.google.com/support/privacy |
| MET Norway | Rounded coordinates | https://api.met.no/doc/TermsOfService |
| Google Gemini / NVIDIA / Groq / OpenRouter / Anthropic / OpenAI / a server the user enters (user's choice, optional) | The picked image, the prompt, the user's own API key | The provider's own privacy policy |
