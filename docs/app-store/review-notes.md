# Notes for App Review (M6)

The full notes. App Store Connect takes 4,000 characters: paste `review-notes-paste.txt` instead, and keep both in step.

---

Thank you for reviewing Widget Studio.

**In-app purchases.** Settings → Membership → Upgrade to Pro shows the monthly, yearly and lifetime plans. Restore Purchases, Redeem a Gift Code (Apple's sheet) and Manage Subscription are on the same screens. "Continue with Free" is always visible. Free keeps five saved designs; the sixth save shows the same screen. Nothing is deleted when a subscription ends.

**Sharing and QR.** My widgets → a design → Share Widget makes a design file and a picture with a QR code. Create → Import Widget via QR reads it with the camera, from Photos or from the file. A code holds a design only: never code to run, a link to open or a purchase.

**No login.** The app has no account. It reads its settings and additional template files (JSON data, checked and drawn by the app's own renderer) from Firebase; nothing it downloads is code, and it works without that connection. Everything works offline except the weather and the optional "Create from image" feature.

**How to see the app's main function**
1. Open the app → Gallery → tap any template → Customize → Save. The design appears in "My widgets". Every template has its own layout for small, medium and large; the editor switches between them at the top.
2. Add a widget from the Home Screen: touch and hold → Edit → Add Widget → Widget Studio → pick a size → Add Widget. Then touch and hold the widget → Edit Widget → Design: choose any saved design or template (searchable, with a Light/Dark appearance option). A new widget asks to choose a design until one is picked.
3. Location (weather, prayer times, Qibla) and Health (steps, sleep) are optional. Without them the widgets show "--" and the app explains how to allow access.

**Create from image (optional, bring your own key).** The app has no built-in AI account. The user pastes their own API key in Settings → AI (Google Gemini, NVIDIA, Groq, OpenRouter, Anthropic, OpenAI or a compatible server). A free Google Gemini key works: https://aistudio.google.com/apikey. Before the first upload to a provider, the app shows a consent sheet naming the provider; consent can be withdrawn in Settings → AI. The image (downscaled, metadata removed) goes directly from the device to that provider; the AI returns a JSON description of a widget that the app validates and draws with its own native renderer. **No code is downloaded or executed.** All other features work without a key. If you'd like to try it, any free Gemini key will do; we can't include one because keys are personal.

**Lock Screen widgets and On tap.** In the editor, set a design to Lock Screen, then Content → On tap chooses what a tap opens: an app, a link or an action. The app opens first and passes the tap on. A camera tap opens the Camera app; if iOS refuses, the app shows the system camera (the camera permission is also used to scan a design's QR code) and saves the photo to the user's library. The torch option turns the torch on while the app is open.

**Tasks.** The Tasks tab keeps its tasks in a "Widget Studio" list in Reminders, after asking for access.

**Health.** Steps, sleep, heart rate and activity are read from Apple Health to show them in widgets. Nothing is written, sent or used as medical advice.

**Live Activity.** Settings → Live Activity starts a timer, countdown, stopwatch or next prayer.

**Shortcut tiles.** iOS widgets can't toggle Wi-Fi, Bluetooth and similar settings, so tile widgets open the app, which runs a Shortcut the user created in Apple's Shortcuts app, through the public `shortcuts://x-callback-url/run-shortcut` URL scheme. On the first tap the app shows a setup screen that explains how to create the Shortcut. No private APIs are used.

**Interactive widgets.** The tasbeeh counter and the stopwatch use App Intents buttons (`Button(intent:)`) inside the widget.

**Support screen.** Settings → About → Diagnostics shows permissions and storage status and can share a plain-text report. It doesn't unlock any feature.

**Ads.** The free version contains Google AdMob. Ads are controlled from our server and are **off at launch**; when we turn them on, they appear (1) in the gallery between templates, labeled "Ad"; (2) as an optional rewarded ad on a Pro template, which opens that template for 24 hours; (3) rarely, when returning from a template to the gallery. Never in the editor, widgets or Live Activities, and never for Pro members. The consent form and the App Tracking Transparency question come before the first ad; refusing changes nothing in the app. Settings → Ad privacy reopens the choices. To see ads during review, tell us and we will turn on Google's test ads for the review build.

**Privacy.** No analytics of our own. No Health data, photo or widget content is ever given to advertising. Health data is read on the device only and never transmitted. Weather requests send coordinates rounded to about 1 km to MET Norway (free, CC BY 4.0, credited in the app). Privacy policy: https://khaledzaki1919.github.io/widget-studio/privacy.html

Contact: khaled96960@gmail.com

---

## Before submitting (checklist)

- [ ] The build comes from `ios/scripts/appstore.sh` on the Mac (developer mode + WS_APPSTORE: no check widget; ADR-040), and Diagnostics → App Group says Shared ✓ on a test install.
- [ ] App Privacy answers entered from `privacy-label.md`, the ads table included.
- [ ] The testflight configuration (which App Review sees) matches what is planned for production, ads included (`docs/ads/owner-guide.md`).
- [ ] Screenshots uploaded from `screenshots/ar` and `screenshots/en` (6.9").
- [x] Weather source allowed in a paid app: MET Norway, CC BY 4.0 (ADR-051).
- [ ] Credit or permission for the reference image's style is not needed: the app ships no part of it (ADR-019, history cleaned).
