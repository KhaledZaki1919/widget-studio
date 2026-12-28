# تشغيل لوحة التحكم والإعدادات عن بُعد (ADR-053)

كل خطوة هنا تعملها أنت مرة واحدة، لأنها تحتاج حسابك في Google. قبلها التطبيق يعمل عاديًا بقيمه المدمجة.

## الطريقة المجانية: خطة Spark (المعتمدة الآن، ADR-055)
التطبيق نفسه يحتاج Remote Config فقط، وهو مجاني. لوحة التحكم وحدها تحتاج Blaze.

1. من [console.firebase.google.com](https://console.firebase.google.com) أنشئ مشروعًا على Spark، بدون Google Analytics.
2. Project settings → Your apps → **iOS**، بالمعرّف `com.khaled.widgetstudio`. نزّل `GoogleService-Info.plist` وضعه في `ios/WidgetStudio/Resources/`. **بدونه لا يستلم التطبيق أي إعدادات.**
3. اطبع ملف الإعدادات على جهازك. الأداة تراجعه ولا ترسل شيئًا:
   ```
   node admin/scripts/spark-config.mjs testflight ads.enabled=true ads.native=true ads.rewarded=true ads.rollout=100
   ```
4. Firebase → Remote Config → Create parameter: الاسم `ws_config_testflight`، النوع **JSON**، والصق الناتج → Save → **Publish changes**.
5. لأي تعديل: شغّل الأداة من جديد بكل القيم التي تريدها، والصق الناتج مكان القديم. لا تعدّل النص بيدك: التطبيق يرفض أي ملف رقمه ليس أحدث.

للإيقاف: نفس الأداة بدون أي `ads.*`. للمتجر المعامل اسمه `ws_config_production`، ولا تنشئه قبل قرارك بتشغيل الإعلانات.

لا يعمل على Spark: لوحة التحكم، نشر قوالب جديدة منها، وتأكيد الخادم للمكافأة. إعلان المكافأة يعمل بدونه، بتأكيد Google داخل التطبيق.

باقي هذه الصفحة للوحة التحكم على Blaze، **ولا تُنفَّذ إلا بقرارك**.

## 1. مشروع Firebase
1. من [console.firebase.google.com](https://console.firebase.google.com) أنشئ مشروعًا. لا تفعّل Google Analytics.
2. حوّل الخطة إلى **Blaze** (الدوال لا تُنشر بدونها). ضع تنبيه ميزانية من Google Cloud → Billing → Budgets.
3. Build → Firestore Database → Create database، وضع **Production**. الموقع لا يمكن تغييره لاحقًا.
4. Build → Authentication → Get started → فعّل **Email/Password** فقط.
5. في Authentication → Settings: رقِّ إلى **Identity Platform** (مطلوب للعامل الثاني)، ثم من User actions أوقف **Enable create (sign-up)**.
6. من Authentication → Users أضف حسابك (بريد وكلمة مرور قوية).

## 2. ربط التطبيق
1. Project settings → Your apps → Add app → **iOS**، بمعرّف التطبيق الموجود في App Store Connect.
2. نزّل `GoogleService-Info.plist` وضعه في `ios/WidgetStudio/Resources/`. فيه معرّف عام وليس سرًا، وفحص الأسرار يسمح به في هذا المكان فقط.
3. في Google Cloud → APIs & Services → Credentials افتح مفتاح iOS:
   - **API restrictions**: Firebase Remote Config API وFirebase Installations API وCloud Firestore API.
   - **Application restrictions → iOS apps**: أضف معرّف التطبيق. نسخة Fast Store تغيّر المعرّف، فلن تستلم التحديثات مع هذا القيد إلا إذا أضفت معرّفها أيضًا.

## 3. نشر اللوحة
على جهاز فيه Node 22 أو أحدث:
```
cd admin
npm ci && npm ci --prefix functions
npm install -g firebase-tools@16.0.1
firebase login
cp .firebaserc.example .firebaserc      # ثم اكتب فيه معرّف المشروع
npm test
firebase deploy
```
اللوحة تفتح على `https://<معرّف المشروع>.web.app`.

## 4. حساب المدير والعامل الثاني
```
gcloud auth application-default login
node admin/scripts/enable-totp.mjs <معرّف المشروع>
node admin/scripts/set-admin.mjs <معرّف المشروع> <بريدك>
```
أول دخول يطلب تأكيد البريد، ثم إضافة تطبيق مصادقة، ثم الدخول من جديد. بدون العامل الثاني يرفض الخادم كل طلب. لإزالة مدير: نفس الأمر الأخير مع `remove`.

## الاستخدام
| تريد | افعل |
|---|---|
| إيقاف ميزة فيها مشكلة الآن | الرئيسية → مفاتيح الطوارئ → إيقاف |
| تغيير عادي | عدّل → حفظ المسودة → نشر |
| الإعلانات | الخطة → الإعلانات (الدليل: `docs/ads/owner-guide.md`). إيقافها فورًا من مفاتيح الطوارئ |
| الرجوع | السجل → رجوع إليها |
| قوالب جديدة | القوالب → ارفع JSON أو ZIP → الحالة «منشور» → نشر |
| تجربة قبل المتجر | انشر في TestFlight، جرّب، ثم «نسخ من TestFlight» في بيئة المتجر وانشر |

**مهم عند إرسال نسخة للمراجعة:** مراجع Apple يرى إعدادات **TestFlight** لا المتجر. اجعلها مطابقة للمتجر قبل الإرسال، ولا تشغّل بعد القبول ميزة لم يرها المراجع.

## تجربة محلية بدون مشروع
`npm run emulators` داخل `admin/` ثم `node admin/scripts/seed-emulator.mjs`، وافتح `http://127.0.0.1:15055`. يحتاج Java 25، والحساب التجريبي مكتوب في السكربت.
