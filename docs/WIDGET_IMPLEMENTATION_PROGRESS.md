# Interactive widget engine: progress

Branch [`feature/advanced-interactive-widget-engine`](https://github.com/KhaledZaki1919/widget-studio/tree/feature/advanced-interactive-widget-engine), started from `main` at [c906ff8](https://github.com/KhaledZaki1919/widget-studio/commit/c906ff89694ebe62396867a57755ff1038a54969). [All changes](https://github.com/KhaledZaki1919/widget-studio/compare/main...feature/advanced-interactive-widget-engine). Release decision: **hold**. No merge, TestFlight, store upload, signing change, ad activation, paid service or subscription change was made.

- What it is and how to write one: [the format](interactive/spec.md) · [short guide in Arabic](interactive/guide-ar.md)
- Why it is built this way: ADR-058 to ADR-066 in [decisions.md](decisions.md)
- Live AI runs, with failures: [trackers-2026-12-31.md](ai-eval/results/trackers-2026-12-31.md)
- Prompt: `ios/WidgetKitCore/Sources/WidgetKitCore/Prompts/generate_v12.md`, `describe_v1.md`, `edit_v1.md`; exported for other AIs in `Resources/Spec/ai/`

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
| Editor: variables, goals, resets, rows, taps, trial with "next day" | VERIFIED (UI test) for the main path | IMPLEMENTED |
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
| A01 | see the live runs | recorded replies VERIFIED, no live run | image and words → import → every button pressed; goal and color changed by words without losing the record | Home Screen, next day |
| A02 | VERIFIED (data layer) | VERIFIED (data layer) | `aCounterWorksWithoutTheWeatherBesideIt`, `gapsNameWhatIsMissing`, `OfflineTest.kt` | switching the network and permissions on a device |
| R01 | VERIFIED | VERIFIED | water, habits, water and coffee, focus timer, weekly, countdown, weather, mood: same importer, checks and expected values | |

## Runs

RUNS_PLACEHOLDER

SwiftLint is not blocking and fails on `main` too (`BulkImport.swift`); the errors in new files were fixed.

## Known limits

- iOS decides when a widget or a control redraws. Midnight and a timer's end are planned in the timeline; the first reading and the first tap after midnight use the new day whatever is on the screen.
- On the owner's Fast Store install there is no App Group: a saved design doesn't reach the Home Screen's "My widget" and the control can't see the choice (ADR-014, ADR-063). The Shortcuts action runs in the app and works.
- A backup holds designs, not counts.
- There are no pictures from CI in this file: the host of GitHub's artifacts isn't reachable from the machine that did this work. Pictures were made with the Android renderer locally and looked at; the iPhone ones were compared by the tests, not by eye.
- VoiceOver and TalkBack: every button has a spoken label in both languages. Nobody has listened to it yet.

## Where to go on

1. Install from a build of this branch on an iPhone (developer build, for the App Group) and an Android phone, and walk through the "Open" column.
2. Look at `package-renders` (`interactive/designs`, `interactive/lock`) and `android-renders` once.
3. A free Gemini key allows about 20 requests a day for each model. Run **AI eval** with `cases` = `trackers` after a change to the prompt.
4. Then decide about merging. Nothing on `main` changes before that.

## Commands

```
swift test --package-path ios/WidgetKitCore
bash scripts/android-local.sh :app:testDebugUnitTest
cd ios && python3 scripts/check-strings.py && xcodegen generate
bash scripts/secret-scan.sh
```
