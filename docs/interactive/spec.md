# Widgets that remember: the format

How a design keeps values, calculates, changes them on a tap and shows them. One contract for the app, the importer, the AI, the editor and both renderers (ADR-058 to ADR-064). The JSON schema is `ios/WidgetKitCore/Sources/WidgetKitCore/Resources/Spec/widget-spec.v1.schema.json`; the readable one the AI gets is `Resources/Spec/ai/schema_reference.md`.

```json
{"state": [
   {"key": "cups", "initial": 0, "min": 0, "goal": 8, "max": 20, "reset": "daily"},
   {"key": "walk", "type": "flag", "reset": "daily"},
   {"key": "left", "formula": "add (sub cups.goal cups) (not walk)"}],
 "layers": [
   {"type": "text", "value": {"en": "{{state.cups}} of {{state.cups.goal}}", "ar": "{{state.cups}} من {{state.cups.goal}}"}, "…": "…"},
   {"type": "ring", "progress": "{{state.cups.progress}}", "…": "…"},
   {"type": "button", "action": "state.run", "arg": "cups += 1", "label": {"en": "One cup more", "ar": "زوّد كوب"}, "…": "…"}]}
```

## Variables

| Field | Values |
|---|---|
| `key` | Letters and digits; what everything else refers to. Two rows may have one name, never one key |
| `type` | `number` (default), `flag` (0 or 1), `choice` with `options`, `timer` (`goal` in seconds), `date` |
| `goal`, `min`, `max`, `initial` | The goal fills the ring; the maximum is where the counter stops |
| `reset` | `never`, `daily`, `weekly`, `monthly`, `custom` with `every` days; `weekStart` |
| `formula` | A calculated variable: read only, no reset |

## Readings: `{{state.<key>}}` or `{{state.<key>.<reading>}}`

- With a goal or a maximum: `progress` (0 to 1, stops at 1), `goal`, `remaining` (never below 0).
- Daily variables: `streak`, `best`, `day0` (today) to `day6`, `week`, `weekDays`, `month`, `monthDays`, `total`, `average`, `history`, `weekHistory`, `chart`.
- `label` (choice), `running` `clock` `time` (timer), `days` `hours` `minutes` (date), `last` (the last change).

A reading that doesn't fit its variable is an error with the reason.

## Commands: button `action` `state.run`, `arg` up to 8 commands with `;`

`cups += 1` · `cups -= 1` · `cups = 0` · `walk = !walk` · `toggle walk` · `next page` · `previous page` · `start focus` · `stop focus` · `toggle focus` · `reset focus` · `last = now` · `undo` · and an ending `if cups >= 2`.

All of them happen or none does. Values stay inside `min` and `max`.

## Formulas: the operation first

`add sub mul div mod gt gte lt lte eq neq and or not round floor ceil abs sum avg min max left count if`. Numbers and variables are the operands, nested ones in parentheses: `if (gte cups cups.goal) 0 (sub cups.goal cups)`. `left water walk read` is how many aren't done and `count` how many are; something with a `goal` (or only a `max`) is done when it gets there, like its streak and its days. Up to 256 bytes and 8 levels. Dividing by zero gives 0. No code runs, ever.

## Limits

24 variables, 30 layers, 8 commands in a tap, 200 KB for one import, 3,660 separate days for each variable (older ones are folded into the total and the best streak).

## Where the values live

By `SavedDesign.stateScope`, on the device only: the design's id, the original's for a linked copy, or the placed widget's on Android when it counts on its own. Never in an export, a shared file, a QR code, a request to an AI or a log. A file that can't be read is set aside, never overwritten.

## Examples that are tested on every push

`ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState/designs/`: water, water and coffee, daily habits, six habits in pages, focus timer, weekly training, mood and plant, countdown, weather with water. `scenarios.json` beside them presses each one and says what must show.

## Checking a design

```
swift test --package-path ios/WidgetKitCore --filter "WidgetScenarioTests|WidgetStateTests|StateAcceptanceTests|ReferenceFormatTests"
swift test --package-path ios/WidgetKitCore --filter ScenarioPictureTests      # pictures; RENDER_OUT=<folder> saves them
bash scripts/android-local.sh :app:testDebugUnitTest
```

In code: `ExternalAI.importWidget(text)` does everything an import does and throws an error with the path. `StateCheck.deadButtons(in:)` names the buttons that never change anything, and `FrozenReadings` the numbers that were typed instead of bound.

## Differences between the platforms

| | iPhone | Android |
|---|---|---|
| Lock Screen widgets | circular, rectangular, inline | none in this app |
| Outside the widget | control (iOS 18), Shortcuts and Action Button (iOS 17) | Quick Settings tile |
| A placed widget with its own record | duplicate the design | choice when placing |
| When it redraws | planned in the timeline, the system decides | after each tap, on the minute ticker and every 15 minutes |

## Going back

Nothing here changes a design that has no `state`. To take the feature out, revert the branch; saved counts stay in `widget-state` and a later version reads them again. How an already installed older version shows a design with `state` has not been tested.
