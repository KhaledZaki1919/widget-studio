# Widget Studio release acceptance

Record the iPhone, OS, app build, language, permission state and timestamps. Every unchecked case below needs a physical iPhone. CI checks data, rendering, interactions in the application and production compilation. A simulator build alone cannot establish that SpringBoard offers a resize handle or that an installed instance migrates.

## Lock Screen and saved designs

- [ ] In Templates or Create, choose Lock Screen and Circular. Customize Battery Ring, save two copies with different names, and confirm the Lock Screen and Circular filters show both.
- [ ] Save a named Rectangular reminder and an Inline custom text design. Verify only the correct sizes appear under My Widgets, then restart the app.
- [ ] Hold the Lock Screen, choose Customize, then Lock Screen. Add Widget Studio below the clock for circular and rectangular, or tap the date row above the clock for inline. Choose the corresponding My designs entry. Check for clear gallery previews.
- [ ] While customizing, tap each placed widget and choose its named design. Confirm incompatible designs are absent. Put two different circles side by side. Edit the older one, save a new third design and check that both selections persist across reloads and restart.
- [ ] Delete one selected design. Verify the other still renders. Re-select from the compact chooser or restore the original from the bin. Check an unrelated deletion never changes the gallery.
- [ ] Check weather, steps, date, countdown, prayer, music and reminders with and without permission. Check privacy while locked, one-line inline text, tint, contrast and edges in both languages.

### Upgrading installed widgets

The original static Lock Screen slots had no per-instance identifier. They cannot recover a choice that was never stored. Tap the existing slot in Customize and choose the design once. If the old slot is still static, remove only that slot, add the matching configurable Widget Studio entry and pick the saved name. Fixed template entries remain separate. Do not delete the saved design or reinstall the app.

## Home Screen and editor

- [ ] Open Edit Widget on a previously installed configurable widget. Check its saved name and appearance. Long-press and switch Small to Medium to Large to Small. Try the corner handle in edit mode on a device that offers it. Leave space on the page. Verify bindings, artwork, aspect and tap targets at each step.
- [ ] Repeat with a custom single-layout design. Use the editor size switch to create independent layouts, edit them, save, reopen and resize again. Check tiny layers, mirrored Arabic layers, edge and corner drags, aspect lock, undo and redo.
- [ ] The original configurable kind identifiers remain registered with the same entities. If iOS retains a fixed-size gallery entry, add the configurable Widget Studio entry once and use Edit Widget to select the original name. Record any disabled sizes as a failure for investigation.

## Music, files and regression

- [ ] Give Music access, queue several tracks in Apple Music and try built-in player, original saved Music Card, AI music widget and rectangular controls. Check play, pause, next, previous, artwork, title, artist and progress. Confirm no Shortcuts setup for native actions. Check denial, empty queue, unlock prompts and explicit custom Shortcuts separately. Third-party transport is outside Apple Music scope.
- [ ] Copy the external prompt with one and multiple designs selected. Check one standalone JSON or a ZIP with one independent JSON per design. Verify the plain-text alternative on a provider without file output.
- [ ] Import a single JSON, a multi-selection and a mixed ZIP. Check names, per-design previews, independent identifiers, destination filters, duplicates and bad-file reports. Try an oversized or unsafe archive and check the library remains intact.
- [ ] Verify the shared App Group in Diagnostics. Check battery against the phone, plug and unplug, record event and visible widget times, exercise counter, timer and tasks, then bulk-delete and restore test copies.
- [ ] After the protected deployment, check processing and the existing internal group in App Store Connect. Install from TestFlight and repeat the cases above. Do not submit for public review.

## Automated coverage

WidgetPickerTests exercises family isolation, independent identifiers, restoration of raw UUID lookups, unavailable selections, corrupt siblings and music compatibility. TemplateLibraryTests validates the catalog. ExternalAITests and BulkImportTests cover copied instructions, sizes, independent files, duplicate handling, unsafe paths and malformed data. The signed workflow checks the build number inside both bundles. The pull request links to the runs and their actual results.
