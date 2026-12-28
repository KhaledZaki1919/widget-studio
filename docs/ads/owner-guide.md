# دليل الإعلانات (ADR-054)

كل الإعلانات **متوقفة** في التطبيق ولوحة التحكم حتى تشغّلها أنت. الخطوات دي محتاجة حساباتك.

## 1. قبل أي حاجة
محتاج مشروع Firebase على الخطة المجانية Spark وملف `GoogleService-Info.plist` جوه التطبيق (أول جزء في `docs/remote/setup.md`). من غيرهم التطبيق يفضل على القيم المدمجة، يعني من غير إعلانات. كل كلمة «اللوحة» تحت معناها على Spark: الأداة `spark-config.mjs` ثم اللصق في Remote Config.

## 2. AdMob
1. **Privacy & messaging** → European regulations → أنشئ رسالة للتطبيق (عربي وإنجليزي) وانشرها. لو مفيش رسالة منشورة، مستخدمو أوروبا مش هيشوفوا إعلانات.
2. من نفس الصفحة: US state regulations → أنشئ رسالة وانشرها.
3. **متعملش** رسالة IDFA explainer: التطبيق بيعرض سؤال Apple بنفسه، ولو عملتها ممكن يظهر سؤالين.
4. **Blocking controls** → اختار الفئات اللي مش مناسبة لتطبيق فيه صلاة (مواعدة، قمار، كحول…). التطبيق بيطلب إعلانات مناسبة لكل الأعمار (G)، بس المراجعة دي قرارك.
5. **Ad units** → تأكد إن Rewarded مضبوط على مكافأة واحدة. الاسم والرقم مش بيأثروا على التطبيق.
6. لما التطبيق ينزل المتجر: App settings → Add store details واربطه بصفحته.
7. **متضغطش أبدًا على إعلان حقيقي في تطبيقك.** سجّل جهازك في Settings → Test devices.

## 3. app-ads.txt
الملف جاهز في `site/app-ads.txt`:
```
google.com, pub-4121949232531243, DIRECT, f08c47fec0942fa0
```
1. قارنه بالسطر اللي في AdMob → Apps → View all apps → app-ads.txt. لو مختلف، سطر AdMob هو الصح.
2. **الملف لازم يكون في أصل الدومين:** `https://khaledzaki1919.github.io/app-ads.txt`. موقع المشروع بينشر تحت `/widget-studio/`، فمينفعش لوحده. الحل: ريبو عام باسم `KhaledZaki1919.github.io` فيه الملف ده، وفعّل له Pages.
3. App Store Connect → صفحة الإصدار → **Marketing URL**: `https://khaledzaki1919.github.io/widget-studio/`. جوجل بتاخد الدومين من الرابط ده بعد ما الإصدار ينزل المتجر.
4. استنى 24 ساعة على الأقل، وبعدها AdMob → app-ads.txt → Check for updates. متعتبرهاش خلصت غير لما AdMob يكتب إنه متأكد.

## 4. App Store Connect
- App Privacy: من `docs/app-store/privacy-label.md` (الجدولين). **من أول إصدار فيه الكود، حتى والإعلانات متوقفة.**
- Age Rating: جاوب إن التطبيق فيه إعلانات.
- ملاحظات المراجعة: من `docs/app-store/review-notes.md`.

## 5. التشغيل
| الخطوة | فين |
|---|---|
| جرّب الأول | اللوحة → بيئة TestFlight → الخطة → الإعلانات: فعّل النوع، والنسبة 100. هتظهر إعلانات Google التجريبية بس |
| شغّل للمتجر | بيئة المتجر: إعلان المعرض والمكافأة، والنسبة 5 |
| زوّد | 5 ← 20 ← 50 ← 100، وبين كل خطوة كام يوم تراقب فيهم التقييمات والأعطال |
| وقف فورًا | الرئيسية → مفاتيح الطوارئ → الإعلانات → إيقاف |

**مراجع Apple** بيشوف إعدادات TestFlight. خليها زي اللي ناوي عليه في المتجر، ومتشغلش بعد القبول حاجة مقلتش عليها في الملاحظات.

## أسماء الإعدادات
| في طلبك | في اللوحة والملف | الافتراضي |
|---|---|---|
| ads_enabled | `ads.enabled` | متوقف |
| native_ads_enabled | `ads.native` | متوقف |
| rewarded_ads_enabled | `ads.rewarded` | متوقف |
| interstitial_ads_enabled | `ads.interstitial` | متوقف |
| native_ad_interval | `ads.nativeInterval` | 15 |
| native_max_ads_per_session | `ads.nativeMaxPerSession` | 2 |
| interstitial_max_per_session | `ads.interstitialMaxPerSession` | 1 |
| interstitial_cooldown_seconds | `ads.interstitialCooldownSeconds` | 900 |
| rewarded_unlock_duration_hours | `ads.rewardedHours` | 24 |
| ads_rollout_percentage | `ads.rollout` | 0 |
| (إضافة) تأكيد الخادم | `ads.rewardedServerCheck` | متوقف |

هي جزء من ملف الإعدادات الواحد لكل بيئة (`ws_config_production` وغيره)، مش مفاتيح منفصلة في Firebase، عشان ملف ناقص أو غلط يترفض كله.

## 6. تأكيد المكافأة من الخادم (اختياري، محتاج Blaze، يعني مش دلوقتي)
1. `firebase deploy` من `admin/` بينشر الدالة `adReward` ومعاها قواعد Firestore.
2. AdMob → Ad units → Rewarded → Server-side verification → الرابط: `https://us-central1-<معرّف المشروع>.cloudfunctions.net/adReward` ← Verify URL.
3. Firestore → TTL: أضف سياسة على الحقل `expireAt` لمجموعتي `rewardClaims` و`rewardTransactions`، عشان السجلات تتمسح بعد أسبوعين زي ما سياسة الخصوصية بتقول.
4. بعد ما Verify URL ينجح: اللوحة → «انتظار تأكيد الخادم للمكافأة». لو شغلته قبل كده، المستخدم هيشوف الإعلان والقالب مش هيفتح.
