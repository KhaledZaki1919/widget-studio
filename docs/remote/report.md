# Remote configuration: implementation report (2026-12-28)

State: pushed to `main` without running CI. **Not compiled, not built, not deployed.** No Firebase project exists yet.

## Verified on this computer
| What | How |
|---|---|
| Configuration rules, access checks, Remote Config conflicts | `npm test` (13 tests) |
| Template checks: all 59 bundled templates and the test specs pass; malformed, unsupported, oversized files and ZIP bombs are refused | same |
| Firestore rules: only published files are readable, nobody can write | emulator, 2 tests |
| Draft, publish, rollback, emergency switch, failed and interrupted release, two editors, copy, rate limits | emulator, 8 tests |
| Dashboard: refused visitor, sign-in, edit, publish, upload with a broken file, emergency, rollback, production confirmation, 3 window sizes, light and dark | headless Chrome against the local Auth, Functions, Firestore and Hosting emulators, with the real security headers |

## Written, never compiled or run
- All Swift: `Remote/`, `RemoteConfigKit`, `RemoteModel`, the gates, the notices, the widget messages, and their tests (`RemoteConfigurationTests`, `RemoteLibraryTests`). Swift can't be compiled on this Windows machine.
- `.github/workflows/admin.yml`.

## Needs the real project or a phone
- Second-factor enrollment and sign-in (the emulator has no authenticator-app support; the server's check itself is unit-tested).
- Publishing to the real Remote Config, real-time delivery, downloading templates, the App Group hand-over to widgets.
- Deployment itself, and `set-admin.mjs` / `enable-totp.mjs`.

## What each control does in the app
| Control | Effect |
|---|---|
| Features (15) | Screen shows a "paused" message; data sources stop being asked; templates leave the gallery |
| Rollout, version range | Share of installs, or only the app versions given |
| Free limit, open Pro tools | Changes the Free plan only |
| Launch offer | At most once per launch, every N days, never on the first day |
| Ads | All three formats, frequency, share of users (ADR-054, `docs/ads/report.md`) |
| Templates | Hide, disable, feature, recommend bundled ones; publish, edit, hide, disable, archive your own |
| Maintenance, updates | A card in the gallery; "critical" is a sheet that can be dismissed |

## Platform limits
- iOS decides when widgets reload; the app asks only when something visible changed. A phone where the app isn't opened keeps its last configuration.
- Bugs in native code still need an App Store release; a switch can only hide the feature.
- Without an App Group (Fast Store install), the extension can't read the configuration and keeps the defaults.
- Android isn't connected.

## After "build"
Push with `[full]`, fix what the compiler finds, run `storekit.yml` on the same commit, then the TestFlight upload, which waits for the owner's approval. App Review submission is a separate decision of the owner.
