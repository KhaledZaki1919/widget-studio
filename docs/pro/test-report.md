# Widget Studio PRO: test report
State on 2026-12-26, branch `feature/pro-sharing`, PR #3. **Not production-ready**: see "Before a public release".

Prices in the pictures are fixtures from `WidgetStudioPro.storekit`. Nothing here is a real purchase, a live App Store price or a camera test.

## Where it ran
| Suite | Where | Result |
|---|---|---|
| Package (`swift test --package-path ios/WidgetKitCore`) | Mac | 443 passed |
| `ShareAndRestoreTests` | iOS 26.3 simulator, Mac | 13 passed |
| `SpecRenderTests` | same | 6 passed, 1 skipped: 12 older Lock Screen pictures (`mono.lock.*`) have no reference yet |
| UI tests | same | every one passed except the purchase step, which needs iOS 26.2; 3 real file picker tests skipped (opt-in) |
| `ProStoreTests` and the two purchase UI tests | iOS 26.2 simulator, GitHub (`storekit.yml`) | 18 passed, three runs in a row; both UI tests passed ([run](https://github.com/KhaledZaki1919/widget-studio/actions/runs/51946819590), commit `723961e`) |
| Compile, developer mode, Xcode 27 | GitHub (`ios.yml`) | passed ([run](https://github.com/KhaledZaki1919/widget-studio/actions/runs/51946819518)) |
| SwiftLint (doesn't block) | GitHub | fails on two errors in `BulkImport.swift` that `main` has too |
| Texts, secrets | Mac | passed (1036 keys in Arabic and English) |
| App Store archive, build 1.0.0 (202612261456) from `1a25ef1` | Mac | signed, uploaded; both bundle IDs and the App Group in place, no debug entitlement, no test switches, StoreKit fixture or key files inside |
| Android | nowhere | not compiled, not run (the owner stopped Android builds) |

StoreKit's test service refuses command-line runs on iOS 26.3 ("is not installed for development"), so purchases run on 26.2.

## Matrix
| Area | Passed | Not run, or only on a device |
|---|---|---|
| Purchases | three plans, cancel, failure, pending then approved, unverified refused, double tap, interrupted delivery, restore with and without purchases | sandbox purchase with an Apple Account |
| Membership | five and the sixth, imports at four, editing at the limit, renewal, canceled renewal, plan switch, expiry, grace, billing retry, refund, both rights together, offline | reinstall, moving to a new phone |
| Gift codes | closing Apple's sheet unlocks nothing | every real code: free, temporary, discounted, used, expired, wrong country (needs the products) |
| Prices | US, Egypt, Saudi Arabia, UAE, UK, Germany, France from fixtures; country change; honest savings | live prices |
| Screens | paywall, membership (five states), sharing, import, in Arabic and English; paywall with large text | VoiceOver by hand, small iPhone |
| Sharing | file and picture from one copy, both in one share sheet, final PNG decodes to the same design, rotated and recompressed picture, several codes, photo only when chosen, QR of an old `WS1:` design | sending through WhatsApp or similar |
| Import safety | damaged, foreign, newer and huge codes; wrong file; false Pro claims; links and actions removed; duplicate asks; no camera | camera scan between two phones, refused camera permission |
| Widgets | every template and size renders | installed widgets before and after Pro ends, refresh, resizing |
| Security | cleaned copies, secret scan, contents of the signed archive | |

## Found and fixed
- Texts whose key is put together in code (plan names, QR errors, some older guide and canvas texts) showed the key. Fixed everywhere; `check-strings.py` refuses it now.
- `DEBUG` was never defined, so test-only code wasn't compiled. Release builds are unaffected.
- After an approval, "waiting" could stay on screen. A connection error wrapped by StoreKit wasn't recognized as offline.
- A plan change or cancellation could show late on the membership screen; the app now listens for it.
- The share button's icon was invisible; a badge was cut off with large text.

## Transfer
| Design | Without internet | Needs |
|---|---|---|
| Fits in a code (`WS1:`, or `WS2:` for a bundled template) | yes | the picture only; `WS2:` needs iOS and the same template version |
| Too large, or with a photo (`WSF1:`) | yes | the file; the picture only names it |
| Opening by link | no | hosting, not built |

`example/` holds a real export, file and picture, of the bundled Signal Clock template with sample data.

## Pictures
`paywall.png` and `paywall-large-text.png` (iOS 26.2, fixture prices), `sixth-design-and-purchase.png` (iOS 26.2, a test purchase), `membership.png` (simulated memberships), `share-and-import.png`, `qr-import.png` (iOS 26.3).

## Before a public release
1. Products, prices, agreements and gift codes in App Store Connect (`owner-guide.md`). None exist yet.
2. A paid Open-Meteo plan or another weather source: the free one excludes apps with subscriptions.
3. `terms.html` goes live only after the merge to `main`.
4. On a real iPhone: sandbox purchase and restore, a gift code, a camera scan, placed widgets after Pro ends.
5. App Store Connect has version 1.0, the project 1.0.0.

**Rollback:** revert the merge. Saved designs keep their format, so older builds open them.
