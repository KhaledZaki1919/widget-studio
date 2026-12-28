export const environments = [['production', 'المتجر'], ['testflight', 'TestFlight'], ['development', 'التطوير']];
export const environmentName = Object.fromEntries(environments);
export const features = {
  aiCreation: ['الإنشاء بالذكاء الاصطناعي', 'إنشاء ويدجت من صورة بمفتاح المستخدم'], externalAI: ['ذكاء اصطناعي آخر', 'التعليمات التي تُنسخ إلى ChatGPT وغيره'],
  widgetImport: ['استيراد الويدجات', 'ملفات وQR. استعادة النسخة الاحتياطية تبقى متاحة دائمًا'], widgetExport: ['مشاركة الويدجات', 'صورة وملف وQR. النسخ الاحتياطي يبقى متاحًا دائمًا'],
  music: ['ويدجات الموسيقى', 'القوالب وأزرار التشغيل'], shortcuts: ['الاختصارات', 'الأزرار التي تشغّل اختصارًا'], liveActivity: ['النشاط المباشر', 'شاشة القفل والجزيرة'],
  weather: ['الطقس', 'مصدر بيانات'], health: ['الصحة', 'مصدر بيانات'], markets: ['الأسعار', 'مصدر بيانات'], feeds: ['بيانات الروابط', 'مصدر بيانات'],
  homeTemplates: ['قوالب الشاشة الرئيسية', 'عرضها في المعرض'], lockTemplates: ['قوالب شاشة القفل', 'عرضها في المعرض'], remoteLibrary: ['القوالب المنشورة من هنا', 'عرض ما تنشره من صفحة القوالب'],
  purchases: ['شراء Pro', 'شاشة الشراء. من اشترى لا يتأثر'],
};
export const tools = { bulkImport: 'استيراد عدة تصاميم', batchShare: 'مشاركة عدة تصاميم', premiumDesign: 'قوالب Pro', advancedStyle: 'أدوات التنسيق المتقدمة' };
/** The same ranges as functions/lib/config.js; a test compares them. */
export const adRanges = { nativeInterval: [5, 100], nativeMaxPerSession: [0, 10], interstitialMaxPerSession: [0, 5], interstitialCooldownSeconds: [60, 86400], rewardedHours: [1, 168], rollout: [0, 100] };
export const lists = { featured: 'مميزة', recommended: 'مقترحة', hidden: 'مخفية', disabled: 'موقوفة' };
export const statuses = { draft: 'مسودة', published: 'منشور', hidden: 'مخفي', disabled: 'موقوف', archived: 'مؤرشف' };
export const topics = { clock: 'ساعة', calendar: 'تقويم', weather: 'طقس', battery: 'بطارية', music: 'موسيقى', health: 'صحة', productivity: 'إنتاجية', photos: 'صور', interactive: 'تفاعلي', prayer: 'صلاة', more: 'أخرى' };
export const kinds = { publish: 'نشر', rollback: 'رجوع', emergency: 'طوارئ' };
export const audit = { publish: 'نشر', rollback: 'رجوع لنسخة', emergency: 'مفتاح طوارئ', 'publish.failed': 'نشر فشل', 'rollback.failed': 'رجوع فشل', 'emergency.failed': 'طوارئ فشلت',
  'draft.save': 'حفظ المسودة', 'draft.copy': 'نسخ مسودة', 'template.upload': 'رفع قوالب', 'template.update': 'تعديل قالب' };
export function warning(code) {
  const [kind, id] = code.split(/:(.*)/);
  return {
    freeDesigns: 'حد التصاميم المجانية أقل من 5: هذا أقل مما وعد به التطبيق.', ads: `الإعلانات ستظهر لنسبة ${id}% من غير المشتركين.`,
    adsIdle: 'الإعلانات مفعّلة لكن لن يظهر شيء: فعّل نوعًا واحدًا على الأقل وارفع النسبة فوق صفر.', interstitial: 'الإعلان بملء الشاشة مفعّل. ابدأ بنسبة صغيرة وراقب التقييمات.',
    rewardedServerCheck: 'المكافأة تنتظر تأكيد خادمك: اضبط رابط التحقق في AdMob أولًا، وإلا لن تُفتح القوالب.',
    launchPrompt: 'سيظهر عرض Pro عند فتح التطبيق.', critical: 'إشعار التحديث المهم سيظهر لكل من عنده إصدار أقدم.', minimumVersion: 'من عنده إصدار أقل من الأدنى سيرى إشعارًا مهمًا.',
    off: `متوقفة: ${features[id]?.[0] ?? id}`, rollout: `لنسبة من المستخدمين فقط: ${features[id]?.[0] ?? id}`, unknown: `قالب غير موجود: ${id}`,
  }[kind] ?? code;
}
export const when = (value) => new Intl.DateTimeFormat('ar-EG', { dateStyle: 'medium', timeStyle: 'short' }).format(value);
