# Reference app gap analysis (2026-12-08)

The owner gave an IPA of an established widget editor (Widgy 27.0.1) as the reference for features and flow. It's the same idea as Widget Studio. **We stand out with AI** (image → widget, the four product rules, auto-wire, Use another AI); everything else should reach the reference's level.

**Used as a reference only.** We read its file list, screen names and English UI strings to list features. We don't copy its code, templates (`.widgy`), wallpapers, patterns, needle/shape art, icons or texts. Fonts it bundles come from their own OFL sources if we add any.

## What the reference has, by area, and where we stand

Legend: ✅ have · 🟡 partly · ❌ missing · ⛔ blocked on the Fast Store install (no App Group, ADR-004/013/014).

### 1. Widget surfaces
| Feature | Us |
|---|---|
| Home screen small/medium/large/XL, 4×6 | ✅ |
| Several "slots" per size, each showing a different saved design | ⛔ store mode has one "My widget" per size, which itself needs an App Group |
| Lock Screen (circular, rectangular, inline) | ❌ |
| Live Activities / Dynamic Island (live timer, small/medium/large) | ❌ |
| Apple Watch complications | ❌ (no watch target) |
| StandBy / tinted / clear modes with per-layer tint options | 🟡 accented rendering exists; no per-layer tint settings |

**Check first:** the reference's home widget uses an intent (`TapActionIntent`) and a configurable widget. If its widgets render on the owner's Fast Store install, ADR-013 ("AppIntent widgets never render on Fast Store") has another cause, and slots become possible.

### 2. Editor
| Feature | Us |
|---|---|
| Layer list, select by tap, drag to move | 🟡 layer list and detail; no drag-on-canvas |
| Group/ungroup, batch reorder, search/filter layers | 🟡 stacks only |
| Align, distribute, copy/paste position and size, snapping guides | ❌ |
| Undo (shake), history | ❌ |
| Effects: shadow, blur, emboss, blend modes, 3D rotation, outline/dash | 🟡 basic stroke only |
| Appear/disappear transitions, content-change animation | ❌ |
| Themes/palettes applied to a whole widget; dark/light dual values | 🟡 palette tokens; no theme picker |
| Transparent background (wallpaper crop by widget position, light/dark) | ❌ |
| Password-protected widgets | ❌ |
| Custom fonts import, font features, huge font library | 🟡 8 bundled families |
| Icon sets (SF Symbols browser, Font Awesome, Material, Ionicons, Unicode) | 🟡 SF Symbols by name, Material on Android |

### 3. Layer types
Text (curved ✅, spans ✅), shapes ✅ (more presets ❌), image ✅, progress bar ✅, ring/circle/line/bar charts 🟡 (`chart`), **gauge with needles** ❌, calendar ✅, agenda list ✅, timeline ❌, stash images ❌.

### 4. Data sources
| Group | Reference | Us |
|---|---|---|
| Date/time, countdowns (daily/weekly/annual, %), time spelled out, world time zones | ✅ | 🟡 countdown by date field; zones ❌ |
| Calendars: Gregorian, **Islamic (Umm al-Qura, civil)**, Hebrew, Persian, Coptic… | ✅ | 🟡 one Hijri binding |
| Weather: current, hourly, daily, feels-like, wind, pressure, humidity, UV, AQI | ✅ | 🟡 no wind/pressure/feels-like per hour |
| Sun and moon: rise/set, phase, illumination, daylight left | ✅ | 🟡 |
| Health: dozens of HealthKit types, daily/weekly/monthly, last reading | ✅ | 🟡 ~20 |
| System: battery mAh/hours left, memory, disk, network, IP, carrier, device model, brightness | ✅ | 🟡 battery, Wi-Fi, BT |
| Music: Apple Music, Spotify, library stats | ✅ | 🟡 now playing |
| Stocks, crypto, exchange rates | ✅ | 🟡 stocks/crypto; rates ❌ |
| **Custom data: JSON URL (with path picker), CSV, RSS, JavaScript** | ✅ | ❌ |
| Fun APIs (quotes, jokes, NASA picture…) | ✅ | ❌ |
| Location: street, city, coordinates, altitude | ✅ | 🟡 city |

### 5. Tap actions
Open URL/app ✅, run Shortcut ✅, media/volume ✅, **set a value / toggle a layer's visibility / step a counter on the widget** 🟡 (tasbeeh, stopwatch), sounds and haptics ❌, password unlock ❌.

### 6. Sharing and library
| Feature | Us |
|---|---|
| Export/import file, many at once, zip | ✅ |
| Share as URL, JSON, **QR code**, image/video preview | 🟡 JSON and files |
| Backups of edited widgets, bin (undo delete) | 🟡 undo for 8 s |
| iCloud sync | ❌ |
| Image stash, wallpapers | ❌ |
| Community gallery (Explore: featured, latest, publish, report) | ❌ needs a backend (no backend by design) |

## Proposed milestones (M8 on)

Ordered by value for the owner and what works on Fast Store. Each is one conversation and one IPA/APK, per the working rules.

1. **M8 – Fast Store check + surfaces:** test the reference's widgets on Fast Store (decides slots); Lock Screen widgets (circular/rectangular/inline from the same spec, accessory canvas); Live Activity for timer/countdown/now playing.
2. **M9 – Editor power:** drag/resize on canvas with guides, align/distribute, copy/paste frame, undo/redo, groups, layer effects (shadow, blur, blend, 3D rotation), themes picker, dual light/dark values.
3. **M10 – Transparent background:** wallpaper screenshot crop by widget position and size for each iPhone/Android screen, light and dark.
4. **M11 – Custom data:** JSON URL with a path picker, CSV, RSS, world clocks, exchange rates, full Islamic calendar options (Umm al-Qura), sun/moon set, more weather and health; each through `capabilities.json`.
5. **M12 – Layers:** gauge with needles, timeline, more shape presets, icon browser (SF Symbols and Material search), font import.
6. **M13 – Sharing:** QR code share/scan, share preview image, backups and bin, image stash.

**AI stays ahead in each milestone:** every new layer, effect, data source and action joins the catalog, prompt, schema, auto-wire and eval (ADR-019, ADR-027, ADR-028), so the AI can draw and wire it the day it ships. Ideas only we have: "describe a change" in the editor (AI edits the current widget), AI theme from a wallpaper, AI fills a custom JSON source's paths.

**Not planned:** a community gallery and accounts (no backend, D-rules); Apple Watch until a paid Apple account exists.
