# الرفع على TestFlight من الماك (ADR-046)

```
bash ~/Documents/widget/ios/scripts/upload-from-mac.sh      # يبني ويوقّع ويرفع
bash ~/Documents/widget/ios/scripts/testflight-status.sh    # وصلت TestFlight ولا لسه
```
- **قبل الرفع:** كل الاختبارات تنجح على محاكي الماك. من غير GitHub.
- **التوقيع:** بشهادة Apple Distribution الموجودة في Keychain الماك، من غير كلمة سر.
- **ملفات التوقيع:** في `~/Documents/WidgetStudio-signing` (خارج المشروع). ممنوع تدخل git أو تتطبع أو تتبعت لحد، وكلمات السر ماتتحفظش في أي ملف.
- **السجلات:** `ios/build/archive.log` و `ios/build/export.log`.
- **التجديد:** الشهادة والـ profiles تنتهي 2027-12-20. ومن أبريل 2027 ترفض Apple أي رفع مبني بـ SDK أقدم من iOS 27 (تحذير ITMS-90725). السكربتين بيقفوا من نفسهم لو Xcode أقدم من 27 أو نسخة Beta، وبيراجعوا الـ archive نفسه قبل الرفع (ADR-067).

---

# الطريقة القديمة: Xcode Organizer (ADR-040)

## مرة واحدة على الماك
1. نزّل **Xcode** من Mac App Store (الأحدث؛ Xcode 27 يضيف المقاس الكبير جدًا تلقائيًا) وافتحه مرة ليكمل التثبيت.
2. Xcode → Settings → **Accounts** → `+` → Apple ID: سجّل بحساب المطوّر.
3. ثبّت Homebrew من https://brew.sh (السكربت يثبّت XcodeGen بنفسه).
4. نزّل المشروع:
   ```
   git clone https://github.com/KhaledZaki1919/widget-studio.git
   cd widget-studio/ios
   ```
5. اعرف **Team ID** (عشرة حروف): developer.apple.com → Account → Membership details.

## مرة واحدة في App Store Connect
1. appstoreconnect.apple.com → Apps → `+` → New App → iOS.
   - الاسم: **ستوديو الويدجت** (والإنجليزي Widget Studio)، اللغة الأساسية العربية.
   - Bundle ID: `com.khaled.widgetstudio` (لو مش في القائمة: شغّل السكربت تحت مرة، هو يسجّله، ثم ارجع).
   - SKU: `widgetstudio`.
2. App Information: الفئة Utilities، رابط الخصوصية `https://khaledzaki1919.github.io/widget-studio/privacy.html`.
3. App Privacy: الإجابات من `privacy-label.md`.
4. صفحة الإصدار 1.0.0: الاسم والوصف والكلمات من `listing.md` (عربي + إضافة English)، الصور من `screenshots/ar` و `screenshots/en`، رابط الدعم، ونص المراجعة من `review-notes.md` في App Review Information → Notes.

## كل مرة ترفع نسخة
```
cd widget-studio/ios
git pull
bash scripts/appstore.sh TEAM_ID
```
السكربت يبني نسخة المتجر (الويدجت القابل للاختيار لكل مقاس، بدون ويدجت الفحص)، يوقّعها بحسابك تلقائيًا، ويفتح **Organizer**:
**Distribute App → App Store Connect → Upload** → Next حتى النهاية.

بعد 10–30 دقيقة تظهر النسخة في App Store Connect → TestFlight. جرّبها على موبايلك (احذف نسخة Fast Store أولًا):
- Diagnostics (اضغط مطولًا على رقم الإصدار) → App Group: **Shared ✓**.
- أضف ويدجت → اضغط مطولًا → Edit Widget → Design: اختر تصميمك.

ثم في صفحة الإصدار: Build → اختر النسخة → **Add for Review** → Submit.

## لو حصل خطأ
- **Signing / No account / No profiles:** تأكد إن الحساب مضاف في Xcode → Settings → Accounts وإن Team ID صحيح.
- **App Group أو HealthKit:** افتح `WidgetStudio.xcodeproj` في Xcode → التارجت WidgetStudio ثم WidgetStudioWidgets → Signing & Capabilities → اختر الـ Team؛ Xcode يسجّل الإمكانيات، ثم شغّل السكربت تاني.
- **Upload: bundle ID غير موجود:** اعمل سجل التطبيق (فوق) وارفع تاني من Organizer (Window → Organizer).
- السجل الكامل: `ios/build/appstore-archive.log`.
