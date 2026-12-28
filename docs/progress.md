# Progress: remote configuration and dashboard (ADR-053), 2026-12-28
- Written, local commits only; details and what is verified: `docs/remote/report.md`. Swift not compiled yet (waiting for the owner to say build).

# Progress: brief + sharing (ADR-047), 2026-12-25
- Done on iOS and tested on the simulator; the Kotlin twins are written. Android's spec, design and AI code compiled on the Mac and passed 152 logic checks (auto-wire vectors, imports, sharing); its screens and the Gradle suite haven't been built.
- Not verified: the live AI eval on prompt v11, and everything that needs a phone (battery against the status bar, taps, opening a shared file from WhatsApp).

# Progress: On tap and all-size AI files (ADR-043), 2026-12-24
- Done: On tap for Lock Screen widgets, `sizes` in imported replies, the new copied instructions (sizes, buttons, self-test, ZIP).
- Not verified: the instructions with a real ChatGPT, Claude or Gemini chat; the app links and taps on a real Lock Screen.

# Progress: owner's fixes after the Codex update (ADR-042), 2026-12-22

## Done
- Editor: Home or Lock Screen per design, a layout for each, My widgets section and card menu; pictures for app logos; exact battery through a Shortcuts action (Settings → Battery accuracy).
- Prompt v10, review v2 (on by default), reply repairs, half and quarter circles, shaded halftone, 60 progress dots, one-letter week days. New eval cases `draw-q-*`.

## AI eval for prompt v10 (gemini-3.5-flash-lite, review on)
| Run | Returned | What it showed |
|---|---|---|
| 51043883118 | 4 of 6 | Quarter tiles mirrored; cloud swapped for the stock art; empty `path` bent text. One 503 |
| 51047596073 | 1 of 6 | Four replies lost to `columns` on a stack, one to a missing `background`: now repaired |
| 51049281073 | 4 of 5 | Cloud, player and 6 of 8 tiles match; the week strip fixed its mark on one day (rule added). One 429 |

Wiring and the four rules were 100% on the widgets returned. The full 27-case set hasn't run on v10 (daily quota).

## Not verified on a phone
- Whether the Shortcuts automation reloads battery widgets promptly, and how the new Lock Screen layouts look on a real Lock Screen.

# Progress: M8–M13 in one run (ADR-031 … ADR-036), 2026-12-09
The owner asked for M8 to M13 in one go with one IPA and one APK at the end.

## Done
- **M8** (ADR-031): Lock Screen sizes (circular, rectangular, inline) with 4 templates; Live Activity + Dynamic Island (Settings → Live Activity); Android ongoing notification. Owner task left: the Fast Store test of the reference app's configurable widget (ADR-031).
- **M9** (ADR-032): canvas editor (drag, snap guides, align, distribute, nudge, copy frame), undo/redo on iOS, layer shadow/blur/blend, 10 palettes.
- **M10** (ADR-033): transparent background from a home-screen screenshot (iOS position table by screen size; Android manual frame).
- **M11** (ADR-034): custom data from links (JSON path, CSV cell, RSS/Atom titles), moon phase, Hijri day/month/year, Data templates (value, headlines, exchange rate) and Moon Phase.
- **M12** (ADR-035): gauges (ring sweep, ticks, needle), timelines (progressBar markers), shape presets (heart, drop, arrow, plus), icon browser with search, prompt v8 (new bindings ai:true), Battery Gauge and Day Timeline templates. Font import not done (ADR-010).
- **M13** (ADR-036): share a design (file, picture, QR), backup/import, QR from a photo, bin (30 days), photo stash.

## AI eval for prompt v8 (run 48276870461)
gemini-3.5-flash-lite: wiring 95% on 18 cases (model alone 95%; baseline 94%), live/interactive/alive/correct 100%. 27 of 41 widgets returned; the other 14 were Gemini 503 "high demand", not prompt failures. The gate (`wiring-best.json`, `recorded/`) is unchanged.

## Owner test (one IPA + one APK)
- Lock Screen: add the 4 lock widgets; Live Activity: Settings → Live Activity → start a 5-minute timer, lock the phone.
- Editor: Canvas (drag, snap, undo), Effects, palettes, Wallpaper background (screenshot of an empty home screen page), gauge/ticks/needle on a ring, shape presets, icon search.
- Data: Value from a Link (e.g. a JSON URL with `#path`), Headlines (an RSS URL), Exchange Rate, Moon Phase.
- Sharing: My widgets → Share (file, picture, QR); Settings → Backup and sharing (export, import, scan a QR screenshot, bin).

# Progress: image fidelity + fast updates run (ADR-029, ADR-030)

Handoff note for the one-go run (PDF docs/feedback/image-to-widget-issues.pdf + fast widget updates). One IPA and one signed APK at the very end.

## Private eval (never committed)
- private-eval/ and private-eval-out/ are git-ignored (.gitignore). cases.json in private-eval-out lists 23 crops.
- Local Android toolchain: C:/Users/khale/widget-tools (JDK 17, Gradle 8.14.3, SDK 36); run with private-eval-out/gradle.sh.
- Harness: android/app/src/test/.../PrivateEvalTest.kt (does nothing unless PRIVATE_EVAL is set). PRIVATE_EVAL_PHASE=before|after.
- before.mjs / after.mjs write the replies; instructions-before.txt is the copied text used.

## Status (2026-11-12): done
- PDF steps 1-11 on both platforms (ADR-029), fast updates (ADR-030), Xcode 27 compile + IPA on the xcode-27 runner.
- After-eval done on the same 23 images (scores in private-eval-out/compare.md, never committed).
- Last green: iOS run 43217088254 (compile, unit tests, Xcode 27 store + developer/push), Android on b2c8dab.
- Final builds: one manual iOS run (mode ipa: Simulator tests, then the IPA) and one manual Android run (signed APK + aab).
- Open: delays not yet measured on a phone (Diagnostics -> Update speed / Widget reloads); SwiftLint warnings (non-blocking).

## Plan (PDF order) and status
1. [x] Prompt/schema (Swift written: generate_v7.md, schema limits, AISchemaReference, v2 card parsing, parseAll, editor "Copy preview + fix request", "All widgets" toggle; NOT yet: Kotlin mirror of parser/instructions/UI, Gemini responseJsonSchema, CI export round-trip): maxItems 12 + every limit in schema, image-layer line, valid example, structured output (Gemini responseJsonSchema, OpenAI json_schema), compact schema reference in copied text, 1.4 x cap height + minScale, chart counts as one / limit 100, plain string values, specVersion 2. Undocumented items documented.
2. [x] Preview loop: render JSON to PNG for the in-app review; "Copy preview + fix request"; all errors at once with path and widget name.
3. [x] {"widgets":[...]} replies, import of .json/.zip with many.
4. [x] card {shape (+scallop), aspect, inset, cornerRadius, orientation}; canvas = card.
5. [x] chart layer.
6. [x] forecastRow hourly + hourly/rain/uv/aqi bindings.
7. [x] Health bindings (heart, stress, energy, activity, sleep stages, hourly steps).
8. [x] Shapes (line, triangle, polygon, sector, star, scallop), radial stack, arc text, spans, gradient fill, dotGrid levels/mask/sizeByLevel, clock options, progress knob.
9. [x] Calendar rows week/2weeks, end time, calendar name/color, list subtitle/detail2, week.dN bindings.
10. [x] Any SF Symbol + Android fallback, icon style, new actions.
11. [x] media.appIcon, app.<field>.icon, user_image back.
12. [x] stock (Yahoo chart endpoint; earbuds/screen time Android only)/crypto, earbuds, screen time (catalog support or unsupported).
B. [ ] Fast updates iOS (xlarge, Text styles, reload after intents/background, long timelines, reload log, push behind WS_DEVELOPER, Diagnostics) and Android (event service, throttle, battery-optimisation screen, XL receiver, delays).

# Progress: rules, states, tasks, delete run (ADR-028)

Handoff note for the run the owner asked for in one go. One IPA and one signed APK at the very end. Decisions are in ADR-028.

## Done
- Standing rules in `CLAUDE.md`, detectors (`DesignRules`), post-pass (`AutoWireRules`), four-metric gate.
- `states` layer, conditions, built-in sets, time shares, `weather.kind`, `forecast.N.*`, prompt v6, editor States panel.
- Android taps: live session redraw, absolute tap areas, ten-child limit, tap log, Diagnostics, Allow access.
- Tasks tab on both platforms, `mono.tasks.*`, `task.toggle`, `task.add`.
- Delete: swipe, long press, editor button, Select mode, Undo, "Design deleted, choose another".
- Templates: `mono.year.dots`, `mono.battery.mood`, `mono.weather.art`, Music Card live; `everyTemplatePasses` on both platforms.

## Open
- Nothing here has run on a real phone. Android's first report comes from Settings → Diagnostics → Copy report.
- Whether the iOS extension gets Reminders on the Fast Store install is unverified.
- The owner's two screenshots weren't in `D:\widget`; the fixed designs come from the written description.

# Progress: interactive widgets run (ADR-027)

Handoff note for the run the owner asked for in one go: every widget live and interactive, plus bulk import and Android sizes. One IPA and one signed APK at the very end. Decisions are in ADR-027 and the capability table in `capabilities.md`.

## Done
- **Catalog:** `Resources/Spec/capabilities.json`, with `Spec/Capabilities.swift` and `spec/Capabilities.kt`. Validators, AI schema, prompt, Use another AI, pickers and auto-wire read it. Drift tests: `CapabilityDriftTests.swift`, `CapabilityCatalogTest.kt`.
- **Providers and actions:** `Data/DeviceData.swift`, `WidgetIntents.swift`, `WidgetActions` in `RootView.swift`; `data/DeviceState.kt` (with `MediaHub`, `MediaListener`), `widget/ActionRouter.kt`.
- **Prompt v5, auto-wire:** `Prompts/generate_v5.md`, `AutoWire.swift`, `AutoWire.kt`, shared vectors in `Fixtures/AutoWire/vectors.json`.
- **Result screen and editor:** Interactive summary, Live data, On tap, permissions after saving, on both platforms.
- **Android sizes:** Small, Medium and Large receivers; the old receiver stays, hidden from the picker.
- **Bulk import:** `BulkImport.swift`, `BulkImport.kt`, screens on both platforms, share and open-with.
- **Import bug:** cause and fix in ADR-027; `ImportPickerUITests`, workflow **Import UI tests**.
- **Templates:** `mono.media.player`, `mono.control.center`, `mono.timer.focus`, snapshots recorded.
- **Eval:** 14 drawn cases, score, gate on every push (`wiring-best.json`, `recorded/`).

## Eval runs (6 allowed, 4 used; the gate holds 14 cases)
| Run | Model | Result |
|---|---|---|
| 1 | gemini-3.5-flash-lite | 94% on 13 cases, model alone 92%. One case failed on a color word, fixed since. This is the gate's baseline |
| 2 | gemini-3.5-flash | Daily quota: 5 of 14 cases, 92% on those. Not comparable |
| 3 | nemotron-3.5-super-vl:free | 100% on 9 cases, 5 lost to the free model's limits. Also the 10 set widgets through v5: 7 returned |
| 4 | nemotron-3.5-super-vl:free | 97% on 3 cases: control center 91%, batteries and compass 100%. Set: battery returned, sleep and timer timed out |

## Open
- Nothing here has run on a real phone. iOS Apple Music from the extension, and whether the extension shares the app's Apple Music, calendar and reminders permission on Fast Store, are unverified.
- Without an App Group (Fast Store), saved designs don't reach the iPhone home screen. The three new templates are how to test live controls there.
- The compass arrow on Android moves once a minute.


# Progress: tests on the Mac (2026-12-22)
- The Mac now has the iOS 26.3 simulator, so app and UI tests run locally. Result on ADR-042: 399 package tests and 14 UI tests pass (7 opt-in UI tests skipped); every snapshot with a reference matches.
- The test scheme sets `region: US`: weeks start on Saturday in an Egyptian region, which changed the week snapshots.
- `StatesLayerView` is split up because the Intel compiler timed out on it.


# Progress: Pro and sharing (2026-12-26, ADR-048)
- On `feature/pro-sharing`, PR #3. Results and what is still open: `docs/pro/test-report.md`; the owner's steps: `docs/pro/owner-guide.md`.


# Progress: songs, late numbers, live icons (2026-12-27, ADR-049)
- Song wiring needs real evidence of music; clocks have four hours of entries; weather is fetched twice an hour and follows the hourly forecast; weather and battery icons in color; a picture from Photos can replace a fixed icon.
- Not checked on a phone yet: how late iOS reloads now, and the memory of 240 entries in a photo-free design.
- Open for the owner: WeatherKit (same numbers as Apple's app) and the Shortcuts automation for the exact battery level.


# Progress: remote configuration and ads (2026-12-28, ADR-053, ADR-054)
- Written and committed locally; not compiled, built or pushed until the owner says so. State and open steps: `docs/remote/report.md`, `docs/ads/report.md`.
