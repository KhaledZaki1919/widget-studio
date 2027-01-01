# Live data and fast buttons: progress

Branch [`feature/advanced-interactive-widget-engine`](https://github.com/KhaledZaki1919/widget-studio/tree/feature/advanced-interactive-widget-engine), started at a71e8df. Release decision: **hold**. No merge, TestFlight, store upload, ad activation, paid service or change of signing material.

- Why it is built this way: ADR-068 in [decisions.md](decisions.md)
- Every source before and after, in Egyptian Arabic: [live-data/report-ar.md](live-data/report-ar.md)
- Every source and action, with policy and evidence: [live-data/inventory.md](live-data/inventory.md), [inventory.json](live-data/inventory.json)
- The iOS 27 SDK: ADR-067 and [WIDGET_IMPLEMENTATION_PROGRESS.md](WIDGET_IMPLEMENTATION_PROGRESS.md)

Status words: **VERIFIED** passed an automated check that reads the result · **IMPLEMENTED** built, no check of the result · **NOT TESTED** needs a phone · **UNSUPPORTED BY THE OPERATING SYSTEM**.

## Causes that were found

**Battery**
1. An exact level from Shortcuts stayed for two hours whenever it was within 5% of the phone's, also after the battery had passed it.
2. The charger was taken from an old stored reading, so the bolt stayed after unplugging.
3. "Full" counted as charging. The number, the ring and the bolt could come from different readings.
4. In the app a slow, older reading could replace a newer one.
5. Entries prepared for the next hours showed the same reading without saying it was old. The placeholder drew a sample battery (87%).
6. iOS tells a closed app nothing about the charger. Android's `isCharging` is late after plugging in, and the bolt came from it.

**Buttons, iPhone**
1. Before it returned, an action asked iOS for the list of widgets, read templates and wrote the log once for each widget kind.
2. The picture after a tap waited for the location, the weather, health and prices: up to 8 seconds.
3. Up to 120 entries were prepared before the first one could show.
4. All records were one file, read and written with every tap; every timeline decoded all saved designs with their logos.
5. 31 of 142 tap areas in the bundled designs were smaller than 44 points, and a picture drawn over a button took its tap (none of the bundled designs, but imported ones can).
6. Nothing on the screen said that a tap had arrived.

**Buttons, Android**
1. 150 ms of waiting after every tap, then every widget was drawn again in any order, each with all data.
2. One counter for all widgets redrew every live widget with each tap.
3. Counter, timer and stopwatch were read, changed and written without a lock: fast taps could be lost.

**Found while testing**
1. Switching on the refresh button in the editor added a row above the switch, which moved 108 points down, away from under the finger. The section now stands above that list, and a UI test checks that the switch stays where it is.
2. "9 hours left" on a battery card from a picture got a tap that started the timer, and a watch's battery showed the timer's progress. Fixed or reported on both platforms.

**Other sources**
1. Prices and custom data turned into "--" after 15 minutes offline, and were fetched one after the other.
2. Android fetched everything every 15 minutes, whatever was placed, and showed old prices as if they were new.
3. No reaction to a new time zone, a restart, battery saver or the network coming back.

## Before and after

Milliseconds, middle of 20 runs (10 for the designs), old and new path in the same run on GitHub's Intel Mac: [run 53008558880](https://github.com/KhaledZaki1919/widget-studio/actions/runs/53008558880), debug build. They measure our own part, not iOS.

| Part of a tap | Before | After | Less |
|---|---|---|---|
| Read, change and save, 1 widget, 30 days | 7.6 | 7.5 | 2% |
| Read, change and save, 12 widgets, a year of days | 101 | 5.7 | 94% |
| Deciding what to reload, 8 widgets | 33 | 4.8 | 85% |
| Opening one of 60 designs | 118 | 2.8 | 98% |
| Values for the entries (120 → 60) | 145 | 73 | 50% |

Not measured, because no tool here can: the time until the picture is on the glass, CPU, memory and energy on a phone. The app now shows its own times under Settings → Diagnostics → Widget Diagnostics & Performance, on both platforms.

## Tests by number

`S` Swift, `K` Kotlin; shared files are in `Fixtures/Refresh/`. Broken examples must fail: `DeckTests.brokenWidgetsAreNoticed`, `LiveWidgetsTests.theCarelessAnswerIsNotLive`.

| Number | Where | Still needs a phone |
|---|---|---|
| BAT-01 … 11, 15 | `battery.json`: S `BatteryTests`, K `BatteryTest`; `deck.json`: S `DeckTests`, K `DeckTest` | the charger itself |
| BAT-12 … 14 | S `aSentLevelRefinesOnlyWhileItIsTheBetterOne`, `aSentLevelIsCheckedBeforeItIsKept` | Shortcuts |
| BAT-16, 17 | S `theCacheNeverKeepsTheBolt` (another process, older writes last) | restart, App Group |
| BAT-18 | IMPLEMENTED | **NOT TESTED** |
| BAT-19 | IMPLEMENTED (`BatteryUpdateIntent`) | **NOT TESTED** |
| BAT-20 | S `everySizeShowsTheSameReading` | two real widgets |
| REF-01, 04, 05, 07, 15 | S `aRefreshAsksOnlyForTheWidgetsOwnSources`, `DownloadsTests`; K `aFailedDownloadWaitsLongerEachTime` | a real download |
| REF-02, 03 | IMPLEMENTED | **NOT TESTED** |
| REF-06, 20 | S `ageComesFromTheMeasurement`, `realDataNeverHasSampleValues`; `deck.json` | |
| REF-08 | S `gapsNameWhatIsMissing`, K `OfflineTest` | taking a permission away |
| REF-09, 10 | `clock.json`, `deck.json` (after midnight) | the visible change at midnight |
| REF-11, 12 | S `aTimerStartsPausesAndGoesOn`, `stopwatchTogglesAndRecordsSessions`; `deck.json` | |
| REF-13 | S `WeatherTests`, `weatherReloadsHourly` | a real download |
| REF-14 | IMPLEMENTED | **NOT TESTED** |
| REF-16 … 18 | S and K `pressesFromEverywhereAddUp`, `deck.json` in three sizes | two real widgets |
| REF-19 | S `WidgetScenarioTests` (inline), `LockScreenLayoutTests` | the Lock Screen |
| AI-01, 03, 04, 05, 06, 07, 08 | `live-widgets.zip`: S `LiveWidgetsTests`, K `LiveWidgetsTest` | |
| AI-02 | the AI eval, cases `live` (see Results) | |
| TAP-01 … 16, 21 … 24, 34, 37 (place), 38, 39 | `deck.json` on both platforms, a finger on a point | a finger on the screen |
| TAP-17, 30, 31 | VERIFIED that a tap touches no network code: S `StateStoreTests`, K `BatteryTest` run it on files alone | without a network |
| TAP-18, 19, 33 | S and K: a new process reads the same record; an old copy never wins | ending the app, restart |
| TAP-20 | iOS asks to unlock the phone first; that is Apple's rule | **NOT TESTED** |
| TAP-25 … 29 | S 1000 presses from two records at once, K 1000 from ten threads; S `anotherFilesLockDoesntHoldUpATap` | |
| TAP-32 | S `aTapIsAnsweredOnceAndWithoutWhatItChanged` | |
| TAP-35, 36, 40 | IMPLEMENTED | **NOT TESTED** |

## Results

Skipped tests are never counted as passed. Last verified app code: **cfcf417** (later commits change tests, scripts and documents only).

| What | Run | Commit | Result |
|---|---|---|---|
| Swift package on a Mac | [53077333305](https://github.com/KhaledZaki1919/widget-studio/actions/runs/53077333305) | cfcf417 | 615 tests passed; the two AI eval tests are skipped without a key and run in their own workflow |
| Android unit tests | same run | cfcf417 | passed (151 test methods, none ignored) |
| Compile, developer mode, App Store build unsigned, package tests | [53077332583](https://github.com/KhaledZaki1919/widget-studio/actions/runs/53077332583) | cfcf417 | passed |
| UI smoke tests, iOS 26.5 | same run | cfcf417 | 11 of 11 passed |
| UI tests of Pro | same run | cfcf417 | 8 of 8 passed |
| Editor: live data in English and Arabic, performance screen, tracker | same run | cfcf417 | 4 of 4 passed; the switch stays in its place |
| Other UI tests | same run | cfcf417 | 9 of 17 passed, 8 skip themselves (live ads, the real file picker, store screenshots) |
| App tests, iOS 26.5 | same run | cfcf417 | 23 of 24 passed, 1 skips itself (`testTemplateSnapshots`, templates without a reference picture). At the first try that test took 900.9 seconds at a limit of 900; it has 1500 now |
| AI from words, cases `live` | [53018365555](https://github.com/KhaledZaki1919/widget-studio/actions/runs/53018365555) | 30c0338 | 2 of 2 work, after two runs that each showed a fault that was fixed |
| AI trackers, same prompt | [53022199990](https://github.com/KhaledZaki1919/widget-studio/actions/runs/53022199990) | 7b8e70b | 4 of 4 work |
| AI from pictures of batteries | [53032920100](https://github.com/KhaledZaki1919/widget-studio/actions/runs/53032920100) | 3887ce6 | 2 of 4 right, 2 with a wrong part; both causes fixed or reported since, not run again |
| Inventory | `node scripts/live-data-inventory.mjs --check` | cfcf417 | 369 entries, 0 problems |

**What made tests fail at random.** Three runs of the Pro tests lost three different tests to time limits. Right after its first start the simulator works at a load of 848 on four cores; seven minutes later it is at 35. The tests now start then, run about 40% faster, and all passed.

Details of the AI runs: [live-2026-12-31.md](ai-eval/results/live-2026-12-31.md). SwiftLint isn't blocking and still fails on two old errors in `BulkImport.swift`.

## On your phone

Nothing below can be done from here. Each line is one minute.

**iPhone** (Settings → Diagnostics shows the times)
1. Put a battery widget on the Home Screen. Open and close the app: the number is the phone's, to within 5%.
2. Make the Charger automation from Settings → Battery accuracy. Lock the phone, connect the charger: the bolt appears. Disconnect: it goes.
3. The same with Low Power Mode. Then look at "What your automation sent" in the app: time and count have moved.
4. Tap + on a counter ten times fast: exactly ten more, and the number dims at the first tap.
5. The same in airplane mode, in Low Power Mode, and in Arabic with the buttons on the other side.
6. Two widgets of the same design: a tap in one changes both. A copy of the design counts alone.
7. Editor → Live Data & Refresh: switch on the refresh button, save, tap it with and without a network.
8. Leave a tracker on the screen past midnight.
9. Restart the phone: counters, timer and designs are as before.

**Android**
1. Battery widget: connect and disconnect the charger with live updates on, then with them off (up to 15 minutes).
2. Ten fast taps on a counter; two widgets of one design; Arabic.
3. Battery saver, a new time zone, a restart, and a night in deep sleep.
4. A price without a network: the last one stays, with its time.

## Limits of the systems

- iOS gives a widget a limited number of updates a day and chooses the moment. No app can promise "every few seconds" or an update the instant the charger is connected without the user's automation.
- iOS rounds the battery level for apps to 5%. Only Shortcuts has the exact one.
- After a tap iOS rebuilds the tapped widget; how long that takes is its own.
- Android may delay the minute alarm (up to 10 minutes in the worst case since Android 12) and background work.
- 24 of 244 tap areas in the bundled designs (both languages) stay under 44 points because their neighbours are close.
- Android's "Energy saving" is one request an hour; its worker can't run more often than every 15 minutes.

## Still open

1. Everything marked NOT TESTED above needs a phone: use the list "On your phone".
2. iOS 27 itself: see [WIDGET_IMPLEMENTATION_PROGRESS.md](WIDGET_IMPLEMENTATION_PROGRESS.md#ios-27-sdk-apples-warning-itms-90725).
3. The picture of a battery pill and the one with a watch were not sent to the AI again after the fix; the same answers are tested on both platforms.
4. A countdown on an Arabic iPhone with iOS 27: in pictures the app makes, the day stays a word. On the Home Screen iOS writes the text itself, perhaps as one letter; look at it once.
