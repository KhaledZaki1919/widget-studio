# Ads: implementation report (2026-12-28)

State: written and committed locally. **Not pushed, not compiled, not built.** No ad, test or real, has been shown by this code yet.

## Verified on this computer
| What | How |
|---|---|
| Ad settings: defaults, ranges, warnings; same rules file as the app's test | `npm test` in `admin/` (18 tests in all, passing) |
| Reward callback: a valid signature is stored once; changed, unsigned, foreign, old and replayed ones are refused; other ad units store nothing | same, with generated keys |
| Three identical callbacks at once store one reward; clients can't write or list claims; ads stop with the emergency switch | Firestore emulator (12 tests in all, passing) |
| The callback's address answers 400, 403 and 405 to bad calls | Functions emulator |
| Dashboard: ad switches, the warning with the percentage, publish, stop at once | headless Chrome, no console errors |
| Texts in both languages, every key present | the string check, run in Node |
| SDK names used in Swift | read in Google's API reference, not compiled |

## Written, never compiled or run
- All Swift: `AdRules`, `AdsKit`, `AdsModel`, the views and hooks, and the tests (`AdRulesTests`, `AdsAppTests`, `AdsUITests`).
- `project.yml` changes (package, app ID, 50 SKAdNetwork IDs, tracking text).

## Where each requirement is tested once it compiles
| Requirement | Test |
|---|---|
| Free and Pro, unknown membership | `membersNeverSeeAds`, `testGalleryShowsLabeledAdsToFreeUsersOnly` |
| Switches, share of users | `switchesAndRollout`, `testAdsAreOffByDefault` |
| Real units only from the App Store | `onlyTheAppStoreCopyGetsRealAds` |
| Placement, session limits, cooldown, retry limit | `placement`, `nativeLimit`, `interstitialGates`, `failuresDontLoop` |
| No fill, blocker | `testNoFillLeavesNoTrace` |
| Reward only when earned, once, one template, ends | `noRewardWithoutTheCallbackAndNoneTwice`, `rewardOpensOneTemplateForAWhile`, `rewardLetsOneTemplateBeSaved`, `testRewardOpensTheTemplateOnlyWhenEarned` |
| Interstitial only on the way back, once | `testInterstitialComesOnTheWayBackOnly` |
| Google's SDK with its test ads | `testLiveTestAds` (needs the network; skipped when Google sends nothing) |
| Extension without ads | `extensionHasNoAds` |

## Has no automatic test
- Consent form accepted and refused, and the tracking question refused: by hand in TestFlight, after the owner publishes the message in AdMob.
- Ads going away at the moment of a purchase or restore: the rule is tested, the live moment needs a TestFlight sandbox purchase.
- Airplane mode, DNS blockers and VPN on a phone; memory, stability and launch time with the SDK (compare launch and memory before and after in Instruments or Xcode Organizer).
- Real ads: only after release, in the App Store copy. Never tap them.

## Manual steps for the owner
`docs/ads/owner-guide.md`: Firebase project, consent messages, blocked categories, app-ads.txt at the root of the domain, Marketing URL, privacy label, the switches. `app-ads.txt` isn't verified until AdMob says so.
