# Interactive widget engine: progress

Branch [`feature/advanced-interactive-widget-engine`](https://github.com/KhaledZaki1919/widget-studio/tree/feature/advanced-interactive-widget-engine), started from `main` at [c906ff8](https://github.com/KhaledZaki1919/widget-studio/commit/c906ff89694ebe62396867a57755ff1038a54969). [All changes](https://github.com/KhaledZaki1919/widget-studio/compare/main...feature/advanced-interactive-widget-engine). Release decision: **hold**. No merge, TestFlight, store upload, signing change, ad activation, paid service or subscription change was made.

- What it is and how to write one: [the format](interactive/spec.md) · [short guide in Arabic](interactive/guide-ar.md)
- Why it is built this way: ADR-058 to ADR-066 in [decisions.md](decisions.md)
- Live AI runs, with failures: [trackers-2026-12-31.md](ai-eval/results/trackers-2026-12-31.md)
- Prompt: `ios/WidgetKitCore/Sources/WidgetKitCore/Prompts/generate_v13.md`, `describe_v1.md`, `edit_v1.md`; exported for other AIs in `Resources/Spec/ai/`

Status words: **VERIFIED** passed an automated check that reads the result · **IMPLEMENTED** built and compiled, no check of the result · **NOT TESTED** needs a device · **UNSUPPORTED** the system doesn't offer it.

## Checklist

| Part | iPhone | Android |
|---|---|---|
| State engine: types, limits, resets, history, undo, timers, choices, moments | VERIFIED | VERIFIED |
| Calculations | VERIFIED | VERIFIED |
| Commands: whole or not at all, taps from two places | VERIFIED | VERIFIED |
| Import: JSON, several, ZIP, the reference format of section 11 | VERIFIED | VERIFIED |
| Checks: dead buttons, frozen readings, paths in errors, repairs | VERIFIED | VERIFIED |
| Widget from an image or from words, change by words | VERIFIED with recorded and live replies | VERIFIED with recorded replies |
| Editor: variables, goals, resets, rows, taps, trial with "next day" | VERIFIED (UI test) from words to My widgets, with a trial and a new goal; the rest of the screens IMPLEMENTED, their edits VERIFIED in shared cases | screens IMPLEMENTED, their edits VERIFIED in shared cases |
| Home Screen drawing, small to large, ar/en, light/dark | VERIFIED on the renderer; device NOT TESTED | VERIFIED on the renderer; device NOT TESTED |
| Lock Screen layouts of trackers | VERIFIED on the renderer; device NOT TESTED | UNSUPPORTED in this app |
| Control Center, Action Button, Shortcuts / Quick Settings tile | IMPLEMENTED, logic VERIFIED; device NOT TESTED | IMPLEMENTED, logic VERIFIED; device NOT TESTED |
| Two widgets of one design apart | by duplicating | VERIFIED (store), choice screen IMPLEMENTED |
| Offline, refused and withdrawn permission | VERIFIED (data layer) | VERIFIED (data layer) |

## Acceptance

Shared cases are in `ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState/`; the same files run in Swift and Kotlin. "Picture" is a pixel comparison on the platform's own renderer.

| ID | iPhone | Android | Evidence | Open |
|---|---|---|---|---|
| W01 | VERIFIED | VERIFIED | `scenarios.json` "one cup and back", values and picture; `WidgetScenarioTests`, `ScenarioPictureTests`, `WidgetScenarioTest.kt` | press on a device |
| W02 | VERIFIED | VERIFIED | "limits": 0, 7, 8, 9, 20 and repeated taps | fast taps on a device |
| W03 | VERIFIED | VERIFIED | the main number and the bar frozen one at a time are refused with the layer's path; `importTrackersAndRejectFrozenOutputs`, `frozenReadingsAreFound` | |
| W04 | VERIFIED | VERIFIED | `conditionalTapNeedsTwoSteps`: refused with `layers[2].arg`, reached after two steps once repaired | |
| H01 | VERIFIED | VERIFIED, no Lock Screen | "mark and unmark": 4 → 3 → 4, check, today's dot, streak and the inline text together | Lock Screen on a device |
| H02 | VERIFIED | VERIFIED | "streak over days": 2, 3, then 0 after a missed day | |
| H03 | VERIFIED | VERIFIED | `renamingAndReorderingKeepEachHabitsDays` | |
| H04 | VERIFIED | VERIFIED | "six habits by pages", long Arabic names drawn and looked at | |
| S01 | VERIFIED | VERIFIED | linked and separate copies after a reload; `QuickActionTest.aWidgetThatCountsAloneLeavesTheOthersAlone` | two real widgets |
| S02 | VERIFIED for the calendar | VERIFIED for the calendar | `clock.json`: midnight while closed, clock set forward and back, both summer-time changes, the date line, week and month | **the time of the visible change at midnight is NOT TESTED** (needs a phone) |
| S03 | VERIFIED | VERIFIED | `aTapHappensWholeOrNotAtAll`, two writers with 25 taps each | |
| I01 | VERIFIED | VERIFIED | `reference-cases.json`, 27 cases; what can't be kept is refused with its path | |
| I02 | VERIFIED | VERIFIED | `mixed-trackers.zip`, damaged files named, older fixtures unchanged | the owner's own old designs on a device |
| I03 | VERIFIED | VERIFIED | `refused.json` (12), five oversized inputs | |
| A01 | VERIFIED live: all four cases work in each of the last four runs, and in the last one every picture is right too (run 10, with the review round the app uses) | the same real answers VERIFIED, no live run | image and words → import → every button pressed and standing over its sign; goal and color changed by words without losing the record; seventeen real answers kept as tests and looked at | Home Screen, next day |
| A02 | VERIFIED (data layer) | VERIFIED (data layer) | `aCounterWorksWithoutTheWeatherBesideIt`, `gapsNameWhatIsMissing`, `OfflineTest.kt` | switching the network and permissions on a device |
| R01 | VERIFIED | VERIFIED | water, habits, water and coffee, focus timer, weekly, countdown, weather, mood: same importer, checks and expected values | |

## Runs

Every run of this branch from the button outside the widget (1525216) on, the failed ones too.

**Interactive tracker regression** (Swift package on macOS, Android unit tests and build)

| Run | Commit | Result |
|---|---|---|
| [52877514211](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52877514211) | a5c29e3 | passed |
| [52879777204](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52879777204) | 1525216 | passed |
| [52880143008](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52880143008) | 63370cd | passed |
| [52881083687](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52881083687) | 1edc6ba | **Swift failed**: Lock Screen buttons without the number they change; fixed in 4fcd342 |
| [52882728948](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52882728948) | 9faa8f7 | **Swift failed**, the same fault |
| [52885704551](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52885704551) | 03ee1b0 | passed |
| [52886421888](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52886421888) | 3f5cd4b | passed |
| [52888034540](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52888034540) | b60b5bc | passed |
| [52890014300](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52890014300) | d98639e | passed |
| [52892046029](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52892046029) | c6640c6 | passed, 558 Swift tests |
| [52901198042](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52901198042) | 898eeef | passed |
| [52902745017](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52902745017) | b82a03a | passed |
| [52904594254](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52904594254) | a00682a | passed, 560 Swift tests in 83 suites, Android build and tests |
| [52906573489](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52906573489) | 9006d47 | passed |
| [52916829234](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52916829234) | 29d9485 | passed |
| [52918698578](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52918698578) | 4502d0f | passed |
| [52920398538](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52920398538) | 081cfd0 | passed |
| [52922360469](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52922360469) | 32d118a | passed, 562 Swift tests in 83 suites, Android build and tests |
| [52933179614](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52933179614) | b856225 | passed |
| [52940202724](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52940202724) | c4a7b7f | passed, 563 Swift tests in 83 suites, Android build and tests: the last change of app code |

**Tracker editor simulator build** (the whole app on a Mac; since 9f59c77 also the tracker UI test)

| Run | Commit | Result |
|---|---|---|
| [52882728933](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52882728933) | 9faa8f7 | built |
| [52886421928](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52886421928) | 3f5cd4b | built |
| [52896713547](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52896713547) | 9f59c77 | built; **the UI test was stopped** after 22 minutes, 7 of them for starting the simulator |
| [52901320558](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52901320558) | af81002 | built; **the UI test never began**: the simulator's accessibility timed out |
| [52904746324](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52904746324) | d850784 | built; **the UI test failed**: "Try it" wasn't there |
| [52910655543](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52910655543) | 090c070 | built; **the UI test failed**: a query timed out on a slow machine |
| [52916829356](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52916829356) | 29d9485 | built; "Try it" was there after the review fix; **the test failed** later, on two buttons with one name |
| [52921152944](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52921152944) | 94b2b78 | built; trial, next day and the variable's page worked; **the test failed** at the goal: the field had no cursor yet |
| [52927720735](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52927720735) | 6da4a96 | built; **the UI test failed** twice: first a query timed out on a stalled simulator, then the new goal was gone after typing (ADR-062, "Numbers as people type them") |
| [52940202795](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52940202795) | c4a7b7f | **passed**: a counter from words, pressed on the preview, the next day, goal 8 → 10, saved, in My widgets |

What the UI test found was real: with the review round that the app has on by default, a water counter came out of "Create" as a clock (ADR-066). Four more runs of this workflow were cancelled because a newer commit replaced them ([52937215930](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52937215930), [52927683375](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52927683375), [52918698642](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52918698642), [52920398525](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52920398525)).

**iOS, `mode=full`** (no IPA, no TestFlight)

| Run | Commit | Result |
|---|---|---|
| [52886555313](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52886555313) | 3f5cd4b | everything passed (compile, developer mode, App Store build unsigned, unit, app tests, `ui-smoke` 11 of 11, `ui-pro` 8 of 8) except `ui-rest`: 9 passed, 8 skipped, **1 failed**, the new tracker test, which couldn't find "Try it". SwiftLint failed (not blocking) |
| [52908363066](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52908363066) | 9006d47 | compile, developer mode, App Store build unsigned, unit, app tests (23 passed, 1 skipped), `ui-smoke` and `ui-pro` passed; `ui-rest` was cancelled for the next run |
| [52921182687](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52921182687) | 94b2b78 | compile, developer mode, App Store build unsigned, unit, `ui-smoke` (11 of 11) and `ui-pro` (8 of 8) passed; app tests 23 passed, **1 failed**: `testTemplateSnapshots` took 916 seconds, 16 over its limit (366 and 839 in the two runs above, 620 to 758 on `main`); `ui-rest` was cancelled for the next run |
| [52929804265](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52929804265) | 6da4a96 | compile, developer mode, App Store build unsigned, unit, app tests (23 passed, 1 skipped) and `ui-smoke` (11 of 11) passed; `ui-pro` passed at the second try, the first had one test stopped by a stalled simulator; `ui-rest` 9 passed, 8 skipped, **1 failed**: the tracker test at the goal, as above |
| [52946426983](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52946426983) | c4a7b7f | **everything that blocks passed**: compile, developer mode, App Store build unsigned, unit, app tests 23 of 24 (1 skipped), `ui-smoke` 11 of 11, `ui-pro` 8 of 8, `ui-rest` 10 of 18 (8 skipped) with the tracker test. SwiftLint failed on the two old errors in `BulkImport.swift` (not blocking). The IPA and TestFlight jobs were skipped, as they should be |

Skipped tests are not counted as passed: `testTemplateSnapshots` (templates without a reference picture), the live ad test, the five tests of the real file picker, and the two store screenshot tests. The same eight UI tests are skipped on `main`.

**AI eval**: ten live runs, in [trackers-2026-12-31.md](ai-eval/results/trackers-2026-12-31.md).

SwiftLint is not blocking and fails on `main` too (`BulkImport.swift`); the errors in new files were fixed.

## iOS 27 SDK (Apple's warning ITMS-90725)

Why and how: ADR-067 in [decisions.md](decisions.md). Workflows: `xcode27.yml` ("iOS 27 SDK"), and `ios.yml` for the IPA and the upload. **Nothing was uploaded, so whether Apple's warning is gone is NOT TESTED**: only an upload the owner approves can show that.

| Part | State | Evidence |
|---|---|---|
| Toolchain on GitHub's free `xcode-27` machines | VERIFIED | Xcode 27.1 (27A9275), `iphoneos27.1`, `/Applications/Xcode_27.1.app` as the image's default; read in every run by `check-sdk.py toolchain` |
| Archive of the App Store build, unsigned | VERIFIED | [run 53077335161](https://github.com/KhaledZaki1919/widget-studio/actions/runs/53077335161), commit cfcf417, the final app code |
| SDK of `WidgetStudio.app` and `WidgetStudioWidgets.appex` | VERIFIED | same run: DTSDKName `iphoneos27.1`, DTXcode `2710`, the SDK in each binary 27.1, MinimumOSVersion 17.0 |
| Store-mode app: entitlements, fonts, privacy manifests | VERIFIED | same run, `build-ipa.sh` |
| Package tests with Swift 6.4 | VERIFIED | same run, 615 tests |
| The same build on iOS 26.5 and 17.5 | VERIFIED | same run, all 11 UI smoke tests on each |
| App tests on iOS 27.0 | **PARTLY** VERIFIED | same run: fonts, every design drawn, mirroring and the picture comparison, 5 of 5. Every template drawn, and the 17 tests of sharing, backup and ads: **NOT TESTED** |
| UI tests on iOS 27.0 | **PARTLY** VERIFIED | 3 of 32 passed: settings ([run 53025508160](https://github.com/KhaledZaki1919/widget-studio/actions/runs/53025508160)), browsing the gallery, and customize, save and find it in My widgets, all in Arabic ([run 53058859908](https://github.com/KhaledZaki1919/widget-studio/actions/runs/53058859908)), on earlier commits of this branch. The other 29 are **NOT TESTED**: GitHub's machines froze or never came. None failed |
| Release refuses an old or beta SDK, before signing and in the archive | VERIFIED | `test-check-sdk.py` (13 cases), `test-require-tested-commit.py` (9 cases); the gate itself accepted cfcf417 and named 16 of 17 iOS 27 parts as not tested |
| Signing with Xcode 27 | **NOT TESTED** | `ios.yml` in `signcheck` mode: needs the owner's approval, uploads nothing |

- **What looks different on iOS 27:** the system shortens the Arabic day in a countdown to one letter ("11 ي"); in the pictures the app makes it stays "11يوم". Labels in the forecast and hourly rows stand half a pixel lower or higher, and one cloud symbol is a little different: harmless. Those four pictures have a second reference for iOS 27; the old ones are unchanged.
- **Found on iOS 17.5:** nothing wrong in the app. A test looked for the delete dialog as a "sheet", which iOS 17 doesn't call it.
- **Why iOS 27 tests stop on GitHub:** three cores and 7 GB; the iOS 27 simulator keeps them at a load of 350 to 700, and some machines freeze without a log. The tests are in 17 small parts for that reason. Ways without cost to run them all: the owner's Mac with Xcode 27 (about half an hour), or "Re-run failed jobs" on another day.
- Only two warnings came from our own code (an actor-isolated constant and an unused result); both are fixed. No dependency had to change.
- Version, identifiers, certificates, profiles, entitlements, deployment protection, Firebase plan and ads are as they were. `main` still has the old workflow until this branch is merged.
- GitHub is short of these machines: a job that gets none within 15 minutes is cancelled, and some lose their connection. "Re-run failed jobs" keeps the parts that passed.

## Known limits

- iOS decides when a widget or a control redraws. Midnight and a timer's end are planned in the timeline; the first reading and the first tap after midnight use the new day whatever is on the screen.
- On the owner's Fast Store install there is no App Group: a saved design doesn't reach the Home Screen's "My widget" and the control can't see the choice (ADR-014, ADR-063). The Shortcuts action runs in the app and works.
- A backup holds designs, not counts.
- There are no pictures from CI in this file: the host of GitHub's artifacts isn't reachable from the machine that did this work. Pictures were made with the Android renderer locally and looked at; the iPhone ones were compared by the tests, not by eye.
- VoiceOver and TalkBack: every button has a spoken label in both languages. Nobody has listened to it yet.

## Where to go on

1. Install from a build of this branch on an iPhone (developer build, for the App Group) and an Android phone, and walk through the "Open" column.
2. Look at `package-renders` (`interactive/designs`, `interactive/lock`) and `android-renders` once.
3. Run **AI eval** with `cases` = `trackers` after a change to the prompt, and draw the answers: pressing alone passed answers that looked or counted wrong in seven of the ten runs.
4. Then decide about merging. Nothing on `main` changes before that.

## Commands

```
swift test --package-path ios/WidgetKitCore
bash scripts/android-local.sh :app:testDebugUnitTest
cd ios && python3 scripts/check-strings.py && xcodegen generate
bash scripts/secret-scan.sh
```
