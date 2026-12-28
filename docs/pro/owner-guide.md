# Widget Studio PRO: owner guide · دليل المالك

Checked on 2026-12-26 against App Store Connect (read-only) and Apple's help pages. Status words: **verified**, **draft**, **pending owner**, **unavailable**.

## Where things stand · الوضع الحالي
| Item | Status |
|---|---|
| App record, version 1.0 "Prepare for Submission" | verified |
| Internal TestFlight group "internal testers" | verified |
| Subscription group, Monthly, Yearly, Lifetime | **pending owner**: the app record has no products yet |
| Prices | **pending owner**: nothing to compare until the products exist |
| Paid Apps Agreement, bank, tax, Small Business Program | **pending owner**: the upload key can't see them |
| Offer codes | **unavailable** until the app is on the App Store and the product is approved |
| Terms page `site/terms.html` | in the repo; live only after the branch is merged to `main` |

The app's version is 1.0.0 in the project and "1.0" in App Store Connect. Apple treats them as different text: set the version there to 1.0.0 before submitting.

## Products to create · المنتجات
Copy the identifiers exactly; they can't be changed or reused later.

| Name | Identifier | Type | العربي |
|---|---|---|---|
| Monthly Pro | `com.khaled.widgetstudio.pro.monthly` | Auto-renewable, 1 month | Pro شهري |
| Yearly Pro | `com.khaled.widgetstudio.pro.yearly` | Auto-renewable, 1 year | Pro سنوي |
| Lifetime Pro | `com.khaled.widgetstudio.pro.lifetime` | Non-consumable | Pro مدى الحياة |

- One subscription group, "Widget Studio Pro". Put monthly and yearly at the **same level** (drag one onto the other), or the app won't compare them fairly and changing plans works differently. · الشهري والسنوي في نفس المستوى داخل مجموعة واحدة.
- Description EN: "All local Pro features". AR: «كل مزايا Pro داخل التطبيق».
- Leave Family Sharing off unless you decide otherwise; it can't be turned off later.

## Target prices · الأسعار المستهدفة
Write the nearest price Apple offers in the "Actual" column. The app shows whatever App Store Connect says, with no update needed.

| Store | Plan | Launch target | Actual | Difference | Later (don't schedule) |
|---|---|---:|---|---|---:|
| Egypt | Monthly | EGP 49 | | | EGP 79 |
| Egypt | Yearly | EGP 349 | | | EGP 549 |
| Egypt | Lifetime | EGP 799 | | | EGP 1,499 |
| United States | Monthly | USD 1.99 | | | USD 3.99 |
| United States | Yearly | USD 14.99 | | | USD 24.99 |
| United States | Lifetime | USD 29.99 | | | USD 59.99 |

- Set the **United States** as the base country, then set Egypt by hand for each product.
- **Lifetime:** Apple keeps the other 174 storefronts comparable and adjusts them for tax and exchange rates. A country you set by hand (Egypt) is no longer adjusted, so review it yourself.
- **Subscriptions:** Apple suggests comparable prices for every country when you set the price. Its help page doesn't promise later automatic changes, so review them yourself.
- **Raising a subscription price later:** choose "Keep the current price for existing subscribers". A lower price reaches everyone automatically. Large increases need each subscriber's consent.

## Steps · الخطوات
Roles: agreements are for the **Account Holder** only. Products, prices and submission: Account Holder, Admin or App Manager. Offer codes: those or Marketing.

| # | English | العربي |
|---|---|---|
| 1 | **Business** → Agreements: the Account Holder reads and accepts the Paid Apps Agreement, then completes bank and tax details. Without an active agreement, purchases don't work, even in tests. | افتح **Business** ثم Agreements. صاحب الحساب يقرأ اتفاقية Paid Apps ويوافق بنفسه، وبعدها يكمّل البنك والضرائب. من غيرها الشراء مش هيشتغل حتى في التجربة. |
| 2 | Small Business Program (optional): enroll at developer.apple.com/app-store/small-business-program. Commission becomes 15% for proceeds up to USD 1 million a year. | برنامج المشروعات الصغيرة (اختياري): قدّم من موقع Apple. العمولة تبقى ١٥٪ لحد مليون دولار في السنة. |
| 3 | Apps → Widget Studio → **Subscriptions** → create the group, then Monthly and Yearly at the same level. | التطبيق ← **Subscriptions** ← اعمل المجموعة، وبعدها الشهري والسنوي في نفس المستوى. |
| 4 | **In-App Purchases** → `+` → Non-Consumable → Lifetime. | **In-App Purchases** ← `+` ← Non-Consumable ← مدى الحياة. |
| 5 | For each: price, availability, name and description in Arabic and English, and a review screenshot (`docs/pro/screenshots/`). | لكل منتج: السعر والدول والاسم والوصف باللغتين وصورة المراجعة (من `docs/pro/screenshots/`). |
| 6 | Test on TestFlight or with a Sandbox account: buy, restore, cancel. No real money is charged. | جرّب من TestFlight أو بحساب Sandbox: شراء واستعادة وإلغاء. مفيش فلوس حقيقية بتتخصم. |
| 7 | The first purchase of each type goes to review **with an app version**: on the version page, add all three products before submitting. | أول منتج من كل نوع لازم يتبعت للمراجعة **مع نسخة من التطبيق**: ضيف التلاتة في صفحة النسخة قبل الإرسال. |

## Free lifetime gift · هدية مدى الحياة مجانًا
Possible once the app is Ready for Distribution and Lifetime is Approved.
1. In-App Purchases → Lifetime → **Offer Codes** → create an offer. Reference name such as "Gift lifetime"; it can't be edited later. · اعمل عرض جديد من Offer Codes جوه منتج مدى الحياة نفسه.
2. Choose **Free Offer**, the countries, and who can use it (never purchased, purchased in the last 30 days, or earlier; choose all for everyone). · اختار Free Offer والدول والمؤهلين.
3. Create **one-time-use** codes: 500 to 25,000 per batch, valid up to 6 months. Send each person one code privately. · أكواد لاستخدام واحد: أقل دفعة ٥٠٠ كود، وصالحة لحد ٦ شهور. ابعت لكل شخص كود لوحده.
4. The six months are the deadline to **redeem**. Lifetime itself doesn't end. · الست شهور دي مهلة استخدام الكود، مش مدة العضوية.

## Temporary gift or discount · هدية مؤقتة أو خصم
1. Subscriptions → Monthly or Yearly → **Offer Codes** → create an offer. Eligibility: new, existing or expired subscribers.
2. Type: Free, Pay as you go, or Pay up front, and its duration.
3. **What happens at the end:** by default it renews at the normal price. Only Free offers can turn auto-renew off. Tell the person which one you chose. · افتراضيًا بيتجدد بالسعر العادي بعد انتهاء الهدية. العرض المجاني بس هو اللي ينفع تقفل فيه التجديد. قول للشخص هيحصل إيه.

**Limits for both types:** 10 active offers per product; about 1 million codes per app per quarter; one code per customer per offer. Custom codes (one word for many people, up to 25,000 redemptions) suit campaigns, not personal gifts. Turning an offer off ends its unused codes for good and doesn't affect people who already redeemed. New codes can take up to an hour to work.

**Testing a code:** create Sandbox codes (10 to 10,000) in the same place and redeem them in the device's Sandbox Account settings (iOS 16.3 or later).

**Where people redeem:** Settings → Membership → Redeem a Gift Code, or the App Store account page → Redeem Gift Card or Code. · من الإعدادات ← العضوية ← استبدال كود هدية.

Never put real codes in the project, screenshots or chats with groups.

## Sending a widget · إرسال ويدجت
1. My widgets → press and hold → **Share Widget** → **Share File + QR Image**. · ودجاتي ← اضغط مطولًا ← مشاركة الويدجت ← مشاركة الملف وصورة QR.
2. On the other phone: Create → **Import Widget via QR** → Camera or Photos → preview → Import. · إنشاء ← استيراد ويدجت بكود QR ← الكاميرا أو الصور ← راجع ← استيراد.

| Design | Picture alone | Needs the file |
|---|---|---|
| Fits in a code (`WS1`) | Works offline, iPhone and Android | No |
| Bundled template too big for a code (`WS2`) | Works offline between iPhones with the same template revision | On Android |
| Large custom design (`WSP1`, ADR-050) | Enough: several codes, and the file inside the picture | Yes |
| Any design with a photo | The design arrives without the photo | For the photo |

Scanning every large design without its file would need hosting: someone to pay for storage, consent, deletion and abuse rules. Nothing like that was built.

## 90 days after launch · بعد ٩٠ يوم
- [ ] App Store Connect → Trends: how many downloads became Pro, by country and plan.
- [ ] Subscriptions → Retention: how many monthly and yearly members stayed.
- [ ] Refunds, reviews and support mail: is five designs the wrong limit?
- [ ] Costs: Apple's fee. Weather is free (MET Norway, ADR-051); above 20 requests a second across all users it asks for a caching server.
- [ ] Decide on the later prices. Keep existing subscribers on their price.

## Before publishing · قبل النشر
- [ ] Merge to `main`, then open `/terms.html` and `/privacy.html`.
- [x] **Weather:** the iPhone app uses MET Norway, free and allowed in paid apps (ADR-051). · الطقس على آيفون بقى من MET Norway: مجاني ومسموح في التطبيقات المدفوعة.
- [ ] Read the terms page yourself; it isn't legal advice.
- [ ] Sandbox purchase, restore and a gift code on a real iPhone.

Sources: Apple's help pages for [subscription offer codes](https://developer.apple.com/help/app-store-connect/manage-subscriptions/set-up-subscription-offer-codes), [in-app purchase offer codes](https://developer.apple.com/help/app-store-connect/manage-in-app-purchases/create-offer-codes-for-in-app-purchases), [purchase prices](https://developer.apple.com/help/app-store-connect/manage-in-app-purchases/set-a-price-for-an-in-app-purchase), [subscription prices](https://developer.apple.com/help/app-store-connect/manage-subscriptions/manage-pricing-for-auto-renewable-subscriptions), [agreements](https://developer.apple.com/help/app-store-connect/manage-agreements/sign-and-update-agreements) and the [Small Business Program](https://developer.apple.com/app-store/small-business-program/).
