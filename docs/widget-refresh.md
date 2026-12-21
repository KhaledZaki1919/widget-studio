# Widget Studio refresh and physical-device verification

The app and extension share the signed App Group when available. Diagnostics shows which container each process resolved. An installation without the entitlement has separate stores. The extension can still read the hardware and public sources it can access. It cannot retrieve the app’s designs or cached measurements in that mode.

## What can change on screen

The table describes the fastest path implemented and the fallback request, not measured iPhone performance. iOS offers no fixed maximum rate for sensor or network widget reloads. [Apple’s scheduling guide](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date) gives a typical budget of 40–70 reloads a day for frequently viewed widgets. Usage, power state and visibility change the allocation. Entries, display updates and executions of a provider are different events.

| Content | Fastest path | Fallback when the app is suspended |
| --- | --- | --- |
| Battery level, charging | UIDevice notifications while executing, coalesced for 120 ms, followed by measurement and kind reload | Read in the provider. Request another timeline in 15 min. A last valid level less than 15 min old can bridge an unknown level |
| Apple Music | Item and playback notifications in the active authorized app. After a player command, allow up to 300 ms for the observed state to change before requesting a timeline. SwiftUI advances elapsed time for playing tracks up to their duration | Read player again at provider execution. Request in 15 min. Playback can change while the extension sleeps |
| Clock | Native current-date formatting for live time and combined HH:mm on iOS 18+. Split digits and analog hands use dated entries | Minute-policy designs schedule the next 59 minute boundaries. System may skip entries. No second-hand guarantee |
| Countdown, stopwatch, focus | Native timer text can tick by seconds without a provider. Add timer-end entry when inside the timeline. Actions request reload after persistence | System text cadence, timeline for surrounding graphics. A paused timer uses its stored remainder |
| Counter and tasks | Native intent updates shared state, then requests affected kinds. Reminders access is required for tasks | Tasks request 15 min. Local counters rely on actions and design policy |
| Calendar, reminders, system, volume | Read on activation and during relevant providers. Calendar boundaries are precomputed | Request 15 min. Active Wi-Fi/cellular route is not a setting or proof of internet connectivity |
| Health | HealthKit query on execution with access. The newest 600 pulse samples are kept in time order. Missing resting pulse stays unavailable | Request 15 min. Transient read errors may use results under three hours old. Missing data does not prove denial |
| Weather, location, prayer | Reuse a fix under a minute old, otherwise request a fix. Use computed local prayer boundaries. Weather reuse requires matching units and less than 5 km of movement | Request within an hour or earlier by design. Weather freshness 55 min, offline limit six hours. Provider location fallback limited to 24 hours |
| Markets and older feed designs | Read on provider execution and in saved-design previews | Request 15 min. Discard expired prices and feed values. No configured or licensed news service ships with the app |
| Photos, static text, other designs | Save, settings changes and app lifecycle reloads | Declared policy, six-hour fallback for no policy. Static My Widget kinds also check within an hour |
| Lock Screen | Same source rules in accessory layouts. Inline supports one line and a symbol | iOS may redact, tint or defer updates. The Home Screen cached-age badge is omitted in accessory layouts |

For mixed designs the earlier applicable deadline wins. A requested deadline is the earliest time WidgetKit may call again. The extension cannot force a frame or measure presentation time. Accessory data should be checked with the device both locked and unlocked.

## Findings and decisions

- App previews previously missed device bindings and timer state. Two snapshot providers had empty inputs. Battery percentage and symbol could come from separate reads, and unknown power state looked unplugged. The providers now use one validated sample and distinguish unknown from false.
- File replacement alone allowed a slow request to replace a newer result. A stable sidecar lock serializes compare-and-write in both processes. Measurements use subsecond timestamps and the reader still accepts legacy ISO dates. Feed and market writes merge per source. Counter, timer and stopwatch intents serialize their mutations. No network await occurs inside the lock.
- Task failures previously requested reloads and every intent reloaded the entire gallery. Reloads now check installed kinds and template dependencies. Configurable and saved kinds may contain arbitrary bindings, so they are included conservatively. Enumeration failure falls back to all kinds. Settings, design edits and background transitions still broadly invalidate.
- Stock and feed bindings map to the app group of bindings. Their cache lifetimes were shorter than their timeline requests. The scheduler now checks parametric names directly.
- Stale artwork and title are cleared when the player has no item. A sent MediaPlayer command does not prove the queue changed. There is no claim of universal Spotify or other-player access.
- No storage-capacity binding exists. No fabricated storage value or disk-space API was added. Accessory batteries and unsupported system switches have no reliable public provider here.
- [Background refresh](https://developer.apple.com/documentation/backgroundtasks/bgtaskrequest/earliestbegindate) cannot ensure execution at a specified time. The app has no independent background synchronization service. No polling timer, silent audio, extra entitlement or location keepalive was added.
- [WidgetKit push](https://developer.apple.com/documentation/widgetkit/updating-widgets-with-widgetkit-push-notifications) needs an eligible signing configuration and a trusted server with an external event to send. The existing developer-only experiment stays out of App Store builds. It cannot know local battery or player changes remotely.
- Gallery removal preserves embedded saved specs. Existing feed bindings still decode and use the compatibility reader. Headlines had an empty source and no default service. The catalog, templates and exported prompt no longer offer these bindings.
- Bulk deletion previously repeated full-list writes and photo copies for each ID. The bin now receives a batch before the active list changes. Undo uses the photos the bin retains. This removes work and memory pressure without claiming a confirmed black-screen reproduction.
- The editor had one trailing resize handle with inconsistent mirrored deltas. Handles now operate in displayed coordinates with optional corner ratio lock. Small layers omit crowded edge controls. System widget size remains controlled by iOS.
- A catalog symbol name was previously trusted without checking the running OS. The renderer now tries available parents and a fallback. A system widget error, a permission message and a missing glyph require separate investigation.

## Device protocol

No physical iPhone timings have been collected. Do not count CI simulator time as widget latency.

1. Install a signed build on an iPhone without attaching the debugger. Record model, iOS, build SHA, locale, Low Power Mode, battery and Background App Refresh settings. Confirm both targets share group.com.khaled.widgetstudio. Repeat with an unshared test configuration.
2. Place battery, music, clock, timer, task and mixed saved widgets. Add circular, rectangular and inline Lock Screen layouts. Record a baseline screenshot, provider details and current time.
3. Use an external camera at a known frame rate. Capture the input event and first correct visible frame in the same recording. For a foreground-only event, report time until the widget becomes visible separately. A hidden screen cannot establish an exact presentation time.
4. Long-press the version in Settings to view Diagnostics. Record request time, provider time, build milliseconds and source timestamps. The interval since a same-kind request is correlation only. A coalesced or independent reload can break attribution. Do not include private titles, locations, tokens or health values in shared logs.
5. Repeat each scenario at least 20 times. Record missing updates and observation windows separately. Compute median and p95 from observed pairs, retaining the sample count. Repeat with the app suspended, screen locked, low power enabled and no network. Compare energy in Instruments over identical workloads.

| Scenario | Check |
| --- | --- |
| Connect, disconnect, full, low battery, unknown | Level, symbol and state agree. No invented zero or false. Recheck after the fallback expires |
| Play, pause, skip, previous, end, deny and revoke | Title, artwork, progress and buttons follow Apple Music. Test an empty queue and a different audio app |
| Timer start, pause, add, resume, expire, reset | No post-expiry count-up. Compare two instances after rapid counter and timer taps |
| Time zone, DST, midnight, locale, prayer | Correct next boundary and 12/24-hour formatting, including Arabic and split digits |
| Slow network, relocation, temperature-unit switch | Older response cannot replace newer results. Check cached age and offline expiry |
| Health and reminders access revoked, locked, restored | Missing values stay unavailable. Failed actions must not report success |
| Edit and resize | Drag every handle in both languages, rotate, overlap, undo, redo, change size, save and reopen |
| Delete one, many, all, repeat and undo | Only selected designs move to the bin. Check photos, empty state, scrolling and relaunch |
| Shortcuts setup, confirmation, removal and missing shortcut | Verify direct link routing on device, including the error callback and the foreground setup path |

Record event type, device, build, state, trial, event frame, first correct frame, frames per second, request time, provider start, provider duration and outcome. Visible milliseconds equal 1000 times the frame difference divided by frames per second.
