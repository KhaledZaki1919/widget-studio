# Widget Studio interactive engine

Development branch [feature/advanced-interactive-widget-engine](https://github.com/KhaledZaki1919/widget-studio/tree/feature/advanced-interactive-widget-engine). Release decision **hold**. No merge, TestFlight, store upload, signing change, ad activation, paid service, or subscription change.

Start [c906ff8](https://github.com/KhaledZaki1919/widget-studio/commit/c906ff89694ebe62396867a57755ff1038a54969) on main. Verified implementation checkpoint [9d76aa8afd43d96c178814a74a9d064147ce2f8d](https://github.com/KhaledZaki1919/widget-studio/commit/9d76aa8afd43d96c178814a74a9d064147ce2f8d). Run `git rev-parse HEAD` for the tip including this report. [All changes](https://github.com/KhaledZaki1919/widget-studio/compare/main...feature/advanced-interactive-widget-engine).

## Evidence by revision

- The baseline iOS run 52758507045 compiled both simulator modes and the unsigned device target and passed package tests. Non-blocking lint failed. App/UI, gate, IPA and upload were skipped.
- First feature runs 52805524211 and 52805642670 were cancelled. No test credit.
- [iOS 280](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52807569347) at f18f2d0 passed 499 package tests in 73 suites including importTrackersAndRejectFrozenOutputs. Lint failed on both pre-existing files and new tracker code. Split the long message and factored operations and validation in 8c7fe7e. Both simulator builds passed. The gate was skipped.
- [Android 62](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52807551580) at f18f2d0 passed testDebugUnitTest and assembleDebug, then built APK and AAB. No store upload. The log did not report a test count.
- [Android 63](https://github.com/KhaledZaki1919/widget-studio/actions/runs/52850651313) targets the new tracker and regression work. Workflow restored to its prior manually disabled state after dispatch.
- Local Swift 6.1.2 and Kotlin 2.2.0 on Java 21 each ran 28 shared scenarios, 12 invalid command cases, two invalid formula graphs, and the four JSON fixture sequences. The runners execute production state code with tap and storage serialization. Python passed 8 tests for tracker conversion and schema projection. Swift syntax parsing and the secret scan passed. Local full package compilation requires Apple frameworks. Android SDK and Google plugin resolution were unavailable locally.

## Acceptance checklist

Checked items cover the indicated level only. A device verdict requires device evidence.

| ID | Evidence | Remaining work |
|---|---|---|
| W01 | Engine +1 gives 1, remaining 7, raw ratio 0.125. Undo restores zero | Confirm each visual reading. Percentage text uses whole percent display |
| W02 | Engine 0, 7, 8, 9, 20, underflow and 25 repeated increments | Rapid native taps on device |
| W03 | Swift importer rejected frozen primary and fill independently | Run pixel assertions on both platforms and generalize beyond ratio patterns |
| W04 | Added two-step goal gate, missing target and unreachable branch tests | Verify native test runs and explore history-dependent conditions |
| H01 | All four real fixture actions and inverses passed in both engines, pending 4→3→4 | Lock Screen refresh and device install |
| H02 | Yesterday, consecutive completion, missed day and leap-day cases passed | Observe actual midnight timeline |
| H03 | Separate keys for duplicate names, local serialization tested | Reorder and rename across app restart, stable IDs across list regeneration |
| H04 | Six habits in three pages wrap back to page one in both cores | Inspect Arabic long text, six-day history, accessibility and clipping |
| S01 | Independent scope tests passed. Linked copies use one scope and ordinary copies start fresh. Imports omit local linkage | Confirm native round trips, resizing and linked layouts on devices |
| S02 | Cairo and New York same-instant reads, history, weekly and monthly boundaries tested | Offline closed-app travel and clock reversal, record visible refresh time |
| S03 | Missing second target rolls back. Added two writers with 25 taps each | Run native cache tests and check process termination and duplicate delivery |
| I01 | Swift and Kotlin native converters matched the offline output. Both tested 1–3 labels including duplicates, goal edits and 3 invalid inputs | Full importer verification for v1, general lists, accessible labels, end-to-end export |
| I02 | Existing import paths retained | Mixed valid and corrupt ZIP, backup and legacy device migrations |
| I03 | Zero goal, cycle, missing operand, unauthorized command and oversized reference rejected by relevant tests | Broader malformed input and migration tests |
| A01 | Prompt v12, schemas, repair limits and fixture imports | Live image plus Arabic request, review, edit goal, save, install, tap and compare |
| A02 | Existing permission and source handling retained | Network disconnect, denied and revoked access on devices |
| R01 | Parity runners cover water, habits, independent counters, formulas and reset periods | Same importer/editor suite for coffee, dedicated weekly tracker, countdown, timer and network templates |

## Contract and constraints

- [Schema](../ios/WidgetKitCore/Sources/WidgetKitCore/Resources/Spec/widget-spec.v1.schema.json), [AI prompt](../ios/WidgetKitCore/Sources/WidgetKitCore/Resources/Spec/ai/system_prompt.md), [catalog](capabilities.md) and [example files](../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState).
- Use specVersion 2 for AI import. Numeric state entries accept key, initial, min, max, goal, reset and formula. Goal and maximum are separate. Resets are never, daily, ISO weekly and monthly. Bind state.KEY, progress, goal, remaining, day0 through day5 and streak. The state.run action accepts bounded assignments. Calculated targets are read-only. No executable AI code.
- Limit 24 variables, 256 UTF-8 bytes per formula, 8 assignments per tap, at most 400 simulated states and 3660 recorded local days per key. Formulas resolve eagerly, including both branches. Division by zero returns zero. Streak can truncate at retention. A linked copy shares values and history, not subsequent independent edits to layout or configuration. Repeated installs of the same saved design still share its scope.
- The editor offers goal, reset and existing formula controls with an isolated trial. Full action/list/condition/source authoring, arbitrary typed state, custom reset policies, general undo and explicit migration tooling remain incomplete.
- Interactive replies containing state allow up to three extra attempts on the configured provider. No provider was invoked for these fixtures. No Claude parity claim. Conversational installation, connected data, control surfaces and full visual self-repair remain unverified. Widget refresh timing belongs to the OS. No promise of immediate background execution.
- Tests added for native region comparison, undo and completion in Arabic and English in both themes. They write interactive PNGs under RENDER_OUT. These checks need real runner results and inspection. No approved reference-image match or accessibility certification.

## Reproduction and next steps

1. Run `SERIALIZATION_LIB=/path/to/jars bash scripts/state-tests/run.sh` with Swift, Kotlin and kotlinx-serialization-core-jvm and json-jvm 1.9.0. Run `python scripts/state-tests/test-reference.py` with jsonschema 4. Convert using `python scripts/state-tests/convert-reference.py input.json > output.json`.
2. Verify current revision with iOS manual mode full only and Android tests. Inspect failed, skipped, cancelled and optional jobs separately. Download package-renders and android-renders and compare each reading, RTL, touch area and undo. Keep Android workflow disabled after use.
3. Complete the open matrix rows above. Prioritize native v1 round trips, stable list identity and permissions. Test small, medium, large, inline, circular, rectangular, Android resize, Control Center, Action Button, App Intents, offline cache, device reboot and concurrent taps.
4. Run a live authorized image plus Arabic Daily Habits request and record model output, before/after and next-day device evidence before any release decision.

## Reference import

The bundled tracker-migration.json is generated by scripts/state-tests/build-migration.py. The native format matcher checks all keys, layout branches, command definitions and operands against the supported section 11 shape. It accepts a title, 1–3 editable habit names, cup default, limit and goal. A changed action, theme or layout outside that contract fails with a path. The converted dark layout enters normal AI validation. The Python converter can also select the light theme. Full arbitrary v1 layouts are outside this subset.

## File inventory

- android/app/src/main/java/com/khaled/widgetstudio/ai/Generation.kt
- android/app/src/main/java/com/khaled/widgetstudio/ai/TrackerMigration.kt
- android/app/src/main/java/com/khaled/widgetstudio/design/Designs.kt
- android/app/src/main/java/com/khaled/widgetstudio/design/SpecValidator.kt
- android/app/src/main/java/com/khaled/widgetstudio/spec/Bindings.kt
- android/app/src/main/java/com/khaled/widgetstudio/spec/Capabilities.kt
- android/app/src/main/java/com/khaled/widgetstudio/spec/StateCheck.kt
- android/app/src/main/java/com/khaled/widgetstudio/spec/WidgetState.kt
- android/app/src/main/java/com/khaled/widgetstudio/ui/Editor.kt
- android/app/src/main/java/com/khaled/widgetstudio/ui/Library.kt
- android/app/src/test/java/com/khaled/widgetstudio/TemplateRenderTest.kt
- android/app/src/test/java/com/khaled/widgetstudio/WidgetStateTest.kt
- docs/WIDGET_IMPLEMENTATION_PROGRESS.md
- docs/capabilities.md
- ios/WidgetKitCore/Sources/WidgetKitCore/AI/AITypes.swift
- ios/WidgetKitCore/Sources/WidgetKitCore/AI/StructuredAI.swift
- ios/WidgetKitCore/Sources/WidgetKitCore/AI/Widget/AIWidgetSchema.swift
- ios/WidgetKitCore/Sources/WidgetKitCore/AI/Widget/TrackerMigration.swift
- ios/WidgetKitCore/Sources/WidgetKitCore/AI/Widget/WidgetGeneration.swift
- ios/WidgetKitCore/Sources/WidgetKitCore/Designs/LockScreenLayout.swift
- ios/WidgetKitCore/Sources/WidgetKitCore/Designs/SavedDesign.swift
- ios/WidgetKitCore/Sources/WidgetKitCore/Designs/SharedStore.swift
- ios/WidgetKitCore/Sources/WidgetKitCore/Prompts/generate_v12.md
- ios/WidgetKitCore/Sources/WidgetKitCore/Render/BindingResolver.swift
- ios/WidgetKitCore/Sources/WidgetKitCore/Resources/Spec/ai/external_rules.md
- ios/WidgetKitCore/Sources/WidgetKitCore/Resources/Spec/ai/schema.many.json
- ios/WidgetKitCore/Sources/WidgetKitCore/Resources/Spec/ai/schema.photo.json
- ios/WidgetKitCore/Sources/WidgetKitCore/Resources/Spec/ai/schema.recreate.json
- ios/WidgetKitCore/Sources/WidgetKitCore/Resources/Spec/ai/schema_reference.md
- ios/WidgetKitCore/Sources/WidgetKitCore/Resources/Spec/ai/system_prompt.md
- ios/WidgetKitCore/Sources/WidgetKitCore/Resources/Spec/ai/version.txt
- ios/WidgetKitCore/Sources/WidgetKitCore/Resources/Spec/capabilities.json
- ios/WidgetKitCore/Sources/WidgetKitCore/Resources/Spec/tracker-migration.json
- ios/WidgetKitCore/Sources/WidgetKitCore/Resources/Spec/widget-spec.v1.schema.json
- ios/WidgetKitCore/Sources/WidgetKitCore/Spec/Bindings.swift
- ios/WidgetKitCore/Sources/WidgetKitCore/Spec/SpecValidator.swift
- ios/WidgetKitCore/Sources/WidgetKitCore/Spec/StateCheck.swift
- ios/WidgetKitCore/Sources/WidgetKitCore/Spec/WidgetState.swift
- ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState/converted.json
- ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState/daily-habits.json
- ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState/paged-habits.json
- ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState/reference.json
- ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState/vectors.json
- ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState/water.json
- ios/WidgetKitCore/Tests/WidgetKitCoreTests/RenderSnapshotTests.swift
- ios/WidgetKitCore/Tests/WidgetKitCoreTests/ReviewRoundTests.swift
- ios/WidgetKitCore/Tests/WidgetKitCoreTests/SharedStoreTests.swift
- ios/WidgetKitCore/Tests/WidgetKitCoreTests/WidgetStateTests.swift
- ios/WidgetStudio/Features/Editor/EditorView.swift
- ios/WidgetStudio/Features/MyWidgets/DesignsModel.swift
- ios/WidgetStudio/Features/MyWidgets/MyWidgetsView.swift
- scripts/state-tests/Main.kt
- scripts/state-tests/build-migration.py
- scripts/state-tests/convert-reference.py
- scripts/state-tests/main.swift
- scripts/state-tests/run.sh
- scripts/state-tests/test-reference.py
