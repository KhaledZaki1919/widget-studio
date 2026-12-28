import { call, isEmulator, leave, resetPassword, role, signIn, startEnrollment, verifyEmail, watch } from './api.js';
import { badge, button, dialog, field, h, icon, select, toast, toggle } from './dom.js';
import * as labels from './labels.js';
import { preview } from './preview.js';

const root = document.getElementById('app');
const pages = [['home', 'الرئيسية', 'home', homePage], ['features', 'الميزات', 'tune', featuresPage], ['pro', 'الخطة', 'star', proPage],
  ['templates', 'القوالب', 'grid', templatesPage], ['notices', 'الإشعارات', 'bell', noticesPage], ['history', 'السجل', 'history', historyPage]];
const state = { env: 'testflight', page: location.hash.slice(1) || 'home', data: null, config: null, busy: false, filter: 'all', contents: new Map() };
const isDirty = () => state.data && JSON.stringify(state.config) !== JSON.stringify(state.data.config);

// MARK: Signing in

const panel = (...children) => root.replaceChildren(h('main', { id: 'main', className: 'center' }, h('div', { className: 'panel' }, children)));

function form(label, fields, submit) {
  const error = h('p', { className: 'error', role: 'alert' });
  const send = h('button', { type: 'submit', className: 'button filled' }, label);
  return h('form', { className: 'panel', onsubmit: async (event) => {
    event.preventDefault();
    send.disabled = true;
    error.textContent = '';
    try { await submit(Object.fromEntries(new FormData(event.target))); } catch (problem) { error.textContent = problem.message; } finally { send.disabled = false; }
  } }, fields, error, send);
}
const codeField = () => field('الرمز من تطبيق المصادقة', h('input', { name: 'code', inputMode: 'numeric', autocomplete: 'one-time-code', pattern: '[0-9]{6}', required: true, maxLength: 6, className: 'ltr' }));

function signInScreen() {
  const email = h('input', { name: 'email', type: 'email', autocomplete: 'username', required: true, className: 'ltr' });
  panel(h('h1', null, 'لوحة تحكم Widget Studio'), h('p', { className: 'small' }, 'للمديرين فقط.'),
    form('تسجيل الدخول', [field('البريد', email), field('كلمة المرور', h('input', { name: 'password', type: 'password', autocomplete: 'current-password', required: true, className: 'ltr' }))], async (values) => {
      const finish = await signIn(values.email, values.password);
      if (finish) panel(h('h1', null, 'الخطوة الثانية'), form('تأكيد', [codeField()], ({ code }) => finish(code)));
    }),
    button('نسيت كلمة المرور', async () => {
      if (!email.reportValidity()) return;
      try { await resetPassword(email.value); } catch { /* The answer is the same whether the account exists or not. */ }
      toast('إن كان الحساب موجودًا فستصلك رسالة.');
    }));
}

async function enrollScreen(user, { isVerified }) {
  if (!isVerified) {
    panel(h('h1', null, 'أكّد بريدك أولًا'), h('p', null, 'يلزم بريد مؤكد قبل إضافة العامل الثاني.'),
      button('إرسال رسالة التأكيد', async () => { try { await verifyEmail(); toast('أُرسلت. افتح الرابط ثم سجّل الدخول من جديد.'); } catch (error) { toast(error.message); } }, 'filled'), button('خروج', leave));
    return;
  }
  try {
    const secret = await startEnrollment(user);
    panel(h('h1', null, 'أضف العامل الثاني'), h('p', null, 'افتح تطبيق مصادقة (كلمات السر من Apple أو Google Authenticator)، أضف حسابًا يدويًا بهذا المفتاح، ثم اكتب الرمز.'),
      h('p', { className: 'mono ltr' }, secret.key), h('a', { href: secret.link, className: 'button tonal' }, 'فتح تطبيق المصادقة على هذا الجهاز'),
      form('تفعيل', [codeField()], async ({ code }) => { await secret.finish(code); toast('تم التفعيل. سجّل الدخول من جديد.'); await leave(); }), button('خروج', leave));
  } catch (error) { panel(h('h1', null, 'تعذرت إضافة العامل الثاني'), h('p', { className: 'error' }, error.message), button('خروج', leave, 'filled')); }
}

watch(async (user) => {
  state.data = null;
  if (!user) return signInScreen();
  panel(h('p', { role: 'status' }, 'جارٍ التحميل…'));
  try {
    const rights = await role(user);
    if (!rights.isAdmin) return panel(h('h1', null, 'لا توجد صلاحية'), h('p', null, 'هذا الحساب ليس مديرًا.'), button('خروج', leave, 'filled'));
    if (!rights.hasSecondFactor) return enrollScreen(user, rights);
    await load();
  } catch (error) { failed(error); }
});

function failed(error) {
  panel(h('h1', null, 'تعذر التحميل'), h('p', { className: 'error', role: 'alert' }, error.message), button('إعادة المحاولة', () => load().catch(failed), 'filled'), button('خروج', leave));
}

// MARK: Data

async function load({ keepEdits = false } = {}) {
  const edits = keepEdits && isDirty() ? state.config : null;
  state.data = await call('overview', { env: state.env });
  state.config = edits ?? structuredClone(state.data.config);
  render();
}

/** One server action at a time; its error is shown and nothing on screen is lost. */
async function run(work, done) {
  if (state.busy) return null;
  state.busy = true;
  document.body.classList.add('busy');
  try {
    const result = await work();
    if (done) toast(typeof done === 'function' ? done(result) : done);
    return result;
  } catch (error) { toast(error.message); return null; } finally {
    state.busy = false;
    document.body.classList.remove('busy');
  }
}
const base = () => ({ env: state.env, draftVersion: state.data.draftVersion });
const save = () => call('saveDraft', { ...base(), config: state.config });

function edit(change, { redraw = true } = {}) {
  change(state.config);
  if (redraw) render(); else drawTop();
}

// MARK: Shell

function render() {
  if (!state.data) return;
  const active = document.activeElement?.id;
  const [, title, , view] = pages.find(([id]) => id === state.page) ?? pages[0];
  document.title = `${title} — Widget Studio`;
  root.replaceChildren(h('div', { className: 'shell' },
    h('header', { className: 'top', id: 'top' }),
    h('nav', { className: 'nav', 'aria-label': 'الصفحات' }, pages.map(([id, label, symbol]) => h('button', {
      type: 'button', id: `nav-${id}`, 'aria-current': id === state.page ? 'page' : null, onclick: () => { state.page = id; history.replaceState(null, '', `#${id}`); render(); window.scrollTo(0, 0); },
    }, h('span', { className: 'pill' }, icon(symbol)), label))),
    h('main', { id: 'main', className: 'content', tabIndex: -1 }, h('h1', null, title), view())));
  drawTop();
  if (active) document.getElementById(active)?.focus({ preventScroll: true });
}

function drawTop() {
  const { live, changes } = state.data;
  const dirty = isDirty();
  const top = document.getElementById('top');
  top.replaceChildren();
  top.append(...[
    h('div', { className: 'grow' }, select(labels.environments, state.env, changeEnvironment, { 'aria-label': 'البيئة', id: 'environment' })),
    badge(live ? `المنشور: ${live}` : 'لم يُنشر شيء', live ? 'good' : ''),
    dirty ? badge('تعديلات غير محفوظة', 'note') : changes.length ? badge(`${changes.length} تغيير لم يُنشر`, 'note') : null,
    button('حفظ المسودة', () => run(async () => { await save(); await load(); }, 'حُفظت المسودة. لم يتغير شيء في التطبيق.'), 'tonal', { disabled: !dirty, id: 'save' }),
    button('نشر', publish, 'filled', { disabled: !dirty && !changes.length && live > 0, id: 'publish' })].filter(Boolean));
}

async function changeEnvironment(env) {
  if (isDirty() && !(await dialog('تجاهل التعديلات غير المحفوظة؟', h('p', null, 'التعديلات في هذه البيئة لم تُحفظ.'), { submit: () => true, label: 'تجاهل', kind: 'danger' }))) return render();
  state.env = env;
  state.contents.clear();
  await run(() => load());
}
window.addEventListener('beforeunload', (event) => { if (isDirty()) event.preventDefault(); });

// MARK: Releases

const changeText = (item) => h('li', null, h('span', { className: 'mono ltr' }, item.path), ': ', h('span', { className: 'ltr' }, short(item.before)), ' ← ', h('strong', { className: 'ltr' }, short(item.after)), item.content && ' (محتوى جديد)');
const short = (value) => value === null ? '—' : typeof value === 'string' ? value.slice(0, 80) : JSON.stringify(value).slice(0, 80);

function warningsOf(config) {
  const known = new Set([...state.data.bundled, ...state.data.templates].map((item) => item.id));
  const list = [];
  if (config.limits.freeDesigns < 5) list.push('freeDesigns');
  const { ads } = config;
  if (ads.enabled && ads.rollout > 0 && (ads.native || ads.rewarded || ads.interstitial)) list.push(`ads:${ads.rollout}`);
  else if (ads.enabled) list.push('adsIdle');
  if (ads.enabled && ads.interstitial) list.push('interstitial');
  if (ads.enabled && ads.rewardedServerCheck) list.push('rewardedServerCheck');
  if (config.paywall.launchPrompt) list.push('launchPrompt');
  if (config.update.mode === 'critical') list.push('critical');
  if (config.update.minimumVersion && config.update.mode !== 'off') list.push('minimumVersion');
  for (const [name, rule] of Object.entries(config.features)) if (!rule.enabled) list.push(`off:${name}`); else if (rule.rollout < 100) list.push(`rollout:${name}`);
  for (const id of new Set(Object.values(config.templates).flat())) if (!known.has(id)) list.push(`unknown:${id}`);
  return list;
}

/** Production asks for the word itself: a habit click can't reach every user. */
function typed(word) {
  if (state.env !== 'production') return { control: null, ready: undefined };
  const input = h('input', { autocomplete: 'off', required: true });
  return { control: field(`اكتب «${word}» للتأكيد، فهذا يصل إلى كل المستخدمين`, input), ready: () => input.value.trim() === word };
}

async function publish() {
  if (isDirty() && !(await run(async () => { await save(); await load(); return true; }))) return;
  const { changes } = state.data;
  const note = h('input', { maxLength: 500 });
  const { control, ready } = typed('نشر');
  const notes = warningsOf(state.config);
  const result = await dialog(`نشر إلى ${labels.environmentName[state.env]}`, h('div', { className: 'panel' },
    changes.length ? h('ul', null, changes.map(changeText)) : h('p', null, 'لا تغييرات. ستُنشر القيم الحالية.'),
    notes.length ? h('div', { className: 'banner' }, h('h3', null, 'راجع قبل النشر'), h('ul', null, notes.map((item) => h('li', null, labels.warning(item))))) : null,
    field('ملاحظة (اختياري)', note), control), { submit: () => call('publish', { ...base(), confirm: 'PUBLISH', note: note.value }), label: 'نشر الآن', ready });
  if (result) { toast(`نُشرت النسخة ${result.revision}.`); }
  if (result) await run(() => load());
}

async function rollback(version) {
  const { control, ready } = typed('رجوع');
  const result = await dialog(`الرجوع إلى النسخة ${version.revision}`, h('div', { className: 'panel' },
    h('p', null, `ستُنشر إعدادات وقوالب النسخة ${version.revision} كنسخة جديدة، وتحل محل المسودة الحالية.`), h('p', { className: 'small' }, 'تصاميم المستخدمين ومشترياتهم لا تتأثر.'), control),
  { submit: () => call('rollback', { env: state.env, revision: version.revision, live: state.data.live, confirm: 'ROLLBACK' }), label: 'رجوع الآن', kind: 'danger', ready });
  if (result) { toast(`عادت كنسخة ${result.revision}.`); await run(() => load()); }
}

async function emergency(target, id, name, off) {
  const [en, ar] = [h('input', { maxLength: 300, className: 'ltr', dir: 'ltr' }), h('input', { maxLength: 300 })];
  const result = await dialog(`${off ? 'إيقاف' : 'تشغيل'}: ${name}`, h('div', { className: 'panel' },
    h('p', null, `ينفذ فورًا في ${labels.environmentName[state.env]} دون نشر باقي المسودة.`),
    off ? h('p', { className: 'small' }, 'التصاميم المحفوظة والمشتريات تبقى كما هي.') : null,
    off && target === 'feature' ? [field('رسالة للمستخدم بالعربية (اختياري)', ar), field('بالإنجليزية (اختياري)', en)] : null),
  { submit: () => {
    if (Boolean(en.value.trim()) !== Boolean(ar.value.trim())) throw new Error('اكتب الرسالة باللغتين أو اتركها فارغة.');
    return call('emergency', { env: state.env, target, id, off, message: { en: en.value.trim(), ar: ar.value.trim() }, confirm: 'NOW' });
  }, label: off ? 'إيقاف الآن' : 'تشغيل الآن', kind: off ? 'danger' : 'filled' });
  if (!result) return;
  toast(`تم. النسخة ${result.revision}.`);
  // The draft got the same switch on the server; unsaved edits get it here.
  if (isDirty()) {
    if (target === 'ads') state.config.ads.enabled = false;
    else if (target === 'feature') state.config.features[id].enabled = !off;
    else state.config.templates.disabled = [...state.config.templates.disabled.filter((item) => item !== id), ...(off ? [id] : [])];
  }
  await run(() => load({ keepEdits: true }));
}

// MARK: Pages

function homePage() {
  const { liveConfig, live, templates, versions } = state.data;
  const last = versions.find((item) => item.revision === live);
  return [
    isEmulator ? h('p', { className: 'banner' }, 'وضع تجريبي على هذا الجهاز. لا شيء يصل إلى تطبيق حقيقي.') : null,
    h('section', null, h('h2', null, 'مفاتيح الطوارئ'), h('p', { className: 'small' }, 'حالة ما هو منشور الآن. الإيقاف ينفذ فورًا، ويصل خلال ثوانٍ لمن فتح التطبيق، ولغيره عند فتحه.'),
      h('div', { className: 'list' }, h('div', { className: 'row' }, h('div', { className: 'grow' }, h('h3', null, 'الإعلانات'), h('p', { className: 'small' }, 'كل الأنواع. التشغيل من صفحة الخطة ثم النشر')),
        badge(liveConfig.ads.enabled ? 'تعمل' : 'متوقفة', liveConfig.ads.enabled ? 'good' : 'bad'),
        liveConfig.ads.enabled ? button('إيقاف', () => emergency('ads', 'ads', 'الإعلانات', true), 'outlined', { 'aria-label': 'إيقاف الإعلانات', id: 'kill-ads' }) : null), Object.entries(labels.features).map(([id, [name, hint]]) => {
        const on = liveConfig.features[id].enabled;
        return h('div', { className: 'row' }, h('div', { className: 'grow' }, h('h3', null, name), h('p', { className: 'small' }, hint)), badge(on ? 'تعمل' : 'متوقفة', on ? 'good' : 'bad'),
          button(on ? 'إيقاف' : 'تشغيل', () => emergency('feature', id, name, on), 'outlined', { 'aria-label': `${on ? 'إيقاف' : 'تشغيل'} ${name}`, id: `kill-${id}` }));
      }))),
    h('section', null, h('h2', null, 'الحالة'), h('div', { className: 'list' },
      line('النسخة المنشورة', last ? `${live} — ${labels.kinds[last.kind]} — ${labels.when(last.at)}` : 'لا شيء بعد. التطبيق يستخدم قيمه المدمجة.'),
      line('القوالب المنشورة', String(templates.filter((item) => item.status === 'published').length)),
      line('حد التصاميم المجانية', String(liveConfig.limits.freeDesigns)))),
    h('section', null, h('h2', null, 'نسخ بيئة أخرى إلى هذه المسودة'), h('p', { className: 'small' }, 'مثلًا: جرّب في TestFlight ثم انسخ إلى المتجر وانشر. لا يُنشر شيء بالنسخ.'),
      h('div', { className: 'actions' }, labels.environments.filter(([id]) => id !== state.env).map(([id, name]) => button(`نسخ من ${name}`, () => copyFrom(id, name), 'outlined')))),
    h('div', { className: 'actions' }, button('تسجيل الخروج', leave)),
  ];
}
const line = (name, value) => h('div', { className: 'row' }, h('span', { className: 'grow' }, name), h('strong', null, value));

async function copyFrom(id, name) {
  const done = await dialog(`نسخ مسودة ${name}`, h('p', null, `إعدادات مسودة ${labels.environmentName[state.env]} تُستبدل بإعدادات ${name}. القوالب الزائدة هنا تعود مسودات ولا تُحذف.`),
    { submit: () => call('copyDraft', { ...base(), from: id }), label: 'نسخ' });
  if (done) await run(() => load(), 'نُسخت إلى المسودة.');
}

const number = (value, onchange, min, max, props = {}) => h('input', { type: 'number', value, min, max, step: 1, required: true, className: 'ltr', ...props,
  onchange: (event) => { if (event.target.reportValidity()) onchange(event.target.valueAsNumber); } });
const versionInput = (rule, key, props = {}) => h('input', { value: rule[key] ?? '', placeholder: '1.2.0', pattern: '[0-9]{1,6}(\\.[0-9]{1,6}){0,3}', className: 'ltr', dir: 'ltr', ...props,
  onchange: (event) => { if (!event.target.reportValidity()) return; edit(() => { if (event.target.value) rule[key] = event.target.value; else delete rule[key]; }, { redraw: false }); } });
const words = (label, value, onchange, max = 300) => ['ar', 'en'].map((lang) => field(`${label} (${lang === 'ar' ? 'عربي' : 'إنجليزي'})`,
  h('textarea', { value: value?.[lang] ?? '', maxLength: max, dir: lang === 'ar' ? 'rtl' : 'ltr', onchange: (event) => edit(() => onchange(lang, event.target.value), { redraw: false }) })));

function featuresPage() {
  return h('section', null, h('p', { className: 'small' }, 'هذه الصفحة تعدّل المسودة. النسبة ثابتة لكل جهاز: رفعها يضيف مستخدمين ولا يبدّلهم.'),
    h('div', { className: 'list' }, Object.entries(labels.features).map(([id, [name, hint]]) => {
      const rule = state.config.features[id];
      return h('div', { className: 'row' }, h('div', { className: 'grow' }, toggle(name, rule.enabled, (on) => edit(() => { rule.enabled = on; }), { id: `feature-${id}` }), h('p', { className: 'small' }, hint)),
        field('نسبة المستخدمين %', number(rule.rollout, (value) => edit(() => { rule.rollout = value; }, { redraw: false }), 0, 100, { id: `rollout-${id}` })),
        h('details', { className: 'wide' }, h('summary', null, 'إصدارات ورسالة'), h('div', { className: 'fields' },
          field('من إصدار', versionInput(rule, 'minVersion'), 'خارج هذا المدى تبقى الميزة تعمل'), field('إلى إصدار', versionInput(rule, 'maxVersion')),
          words('رسالة عند الإيقاف', rule.message, (lang, value) => {
            const message = { en: '', ar: '', ...rule.message, [lang]: value };
            if (message.en || message.ar) rule.message = message; else delete rule.message;
          }))));
    })));
}

function proPage() {
  const { limits, access, ads, paywall } = state.config;
  const adNumber = (name, label, hint) => field(label, number(ads[name], (value) => edit(() => { ads[name] = value; }, { redraw: false }), ...labels.adRanges[name], { id: `ads-${name}` }), hint);
  return [
    h('section', null, h('h2', null, 'الخطة المجانية'), h('div', { className: 'fields' },
      field('عدد التصاميم المحفوظة', number(limits.freeDesigns, (value) => edit(() => { limits.freeDesigns = value; }, { redraw: false }), 1, 500, { id: 'free-designs' }), 'إن قلّ العدد فلا يُحذف شيء محفوظ')),
      h('p', { className: 'small' }, 'افتح أداة Pro للجميع. لا يمكن من هنا قفل أداة مجانية، ولا منح اشتراك أو سحبه.'),
      h('div', { className: 'list' }, Object.entries(labels.tools).map(([id, name]) => h('div', { className: 'row' }, toggle(`${name}: مفتوحة للجميع`, access[id] === 'free', (on) => edit(() => { access[id] = on ? 'free' : 'pro'; }), { id: `access-${id}` }))))),
    h('section', null, h('h2', null, 'عرض Pro عند الفتح'), h('p', { className: 'small' }, 'متوقف: لا تظهر شاشة الشراء إلا إذا طلبها المستخدم.'),
      toggle('عرض Pro عند فتح التطبيق', paywall.launchPrompt, (on) => edit(() => { paywall.launchPrompt = on; }), { id: 'launch-prompt' }),
      h('div', { className: 'fields' }, field('مرة كل (أيام)', number(paywall.everyDays, (value) => edit(() => { paywall.everyDays = value; }, { redraw: false }), 1, 365)))),
    h('section', null, h('h2', null, 'الإعلانات'), h('p', { className: 'small' }, 'لا تظهر أبدًا لمشترك Pro، ولا داخل المحرر أو الويدجات. TestFlight والتطوير يعرضان إعلانات Google التجريبية فقط.'),
      toggle('تفعيل الإعلانات', ads.enabled, (on) => edit(() => { ads.enabled = on; }), { id: 'ads' }),
      h('div', { className: 'fields' }, adNumber('rollout', 'نسبة المستخدمين %', 'ابدأ بـ 5 ثم ارفعها بالتدريج')),
      toggle('إعلان داخل المعرض', ads.native, (on) => edit(() => { ads.native = on; }), { id: 'ads-native' }),
      h('div', { className: 'fields' }, adNumber('nativeInterval', 'إعلان بعد كل (قالب)'), adNumber('nativeMaxPerSession', 'أقصى عدد في الجلسة')),
      toggle('إعلان بمكافأة', ads.rewarded, (on) => edit(() => { ads.rewarded = on; }), { id: 'ads-rewarded' }),
      h('div', { className: 'fields' }, adNumber('rewardedHours', 'مدة فتح القالب (ساعات)')),
      toggle('انتظار تأكيد الخادم للمكافأة', ads.rewardedServerCheck, (on) => edit(() => { ads.rewardedServerCheck = on; }), { id: 'ads-server' }),
      toggle('إعلان بملء الشاشة', ads.interstitial, (on) => edit(() => { ads.interstitial = on; }), { id: 'ads-interstitial' }),
      h('div', { className: 'fields' }, adNumber('interstitialMaxPerSession', 'أقصى عدد في الجلسة'), adNumber('interstitialCooldownSeconds', 'أقل فاصل (ثوانٍ)'))),
  ];
}

function noticesPage() {
  const { maintenance, update } = state.config;
  return [
    h('section', null, h('h2', null, 'رسالة صيانة'), h('p', { className: 'small' }, 'تظهر أعلى المعرض. لا توقف شيئًا.'),
      toggle('إظهار الرسالة', maintenance.active, (on) => edit(() => { maintenance.active = on; }), { id: 'maintenance' }),
      h('div', { className: 'fields' }, words('النص', maintenance.message, (lang, value) => { maintenance.message[lang] = value; }))),
    h('section', null, h('h2', null, 'تحديث التطبيق'), h('p', { className: 'small' }, 'الإشعار المهم يمكن تجاوزه دائمًا، فلا تُحجب الويدجات المحفوظة. الإصلاحات البرمجية نفسها تصل عبر App Store فقط.'),
      h('div', { className: 'fields' },
        field('النوع', select([['off', 'متوقف'], ['optional', 'اختياري'], ['critical', 'مهم']], update.mode, (value) => edit(() => { update.mode = value; }), { id: 'update-mode' })),
        field('أحدث إصدار', versionInput(update, 'latestVersion')), field('أدنى إصدار', versionInput(update, 'minimumVersion'), 'الأقدم منه يرى الإشعار المهم'),
        field('رابط App Store', h('input', { type: 'url', value: update.url ?? '', className: 'ltr', dir: 'ltr', placeholder: 'https://apps.apple.com/app/id…',
          onchange: (event) => edit(() => { if (event.target.value) update.url = event.target.value; else delete update.url; }, { redraw: false }) })),
        words('ما الجديد', update.notes, (lang, value) => { update.notes[lang] = value; }, 2000))),
  ];
}

// MARK: Templates

const readFile = (file) => new Promise((resolve, reject) => {
  const reader = new FileReader();
  reader.onload = () => resolve(reader.result.slice(reader.result.indexOf(',') + 1));
  reader.onerror = () => reject(new Error(`تعذرت قراءة ${file.name}`));
  reader.readAsDataURL(file);
});

async function upload(files) {
  const list = [...files];
  if (!list.length) return;
  if (list.reduce((sum, file) => sum + file.size, 0) > 6_000_000) return toast('الملفات أكبر من 6 ميجابايت معًا.');
  const result = await run(async () => {
    const made = await call('upload', { ...base(), files: await Promise.all(list.map(async (file) => ({ name: file.name, data: await readFile(file) }))) });
    state.contents.clear();
    await load({ keepEdits: true });
    return made;
  });
  if (!result) return;
  await dialog('نتيجة الرفع', h('div', { className: 'panel' }, h('p', null, `جديد: ${result.added.length} — محدّث: ${result.updated.length} — مرفوض: ${result.refused.length}`),
    result.refused.length ? h('ul', null, result.refused.map((item) => h('li', null, h('span', { className: 'mono ltr' }, item.file), ': ', h('span', { className: 'ltr' }, item.reason)))) : null,
    h('p', { className: 'small' }, 'القوالب الجديدة مسودات. اجعل حالتها «منشور» ثم انشر.')));
}

const patch = (id, value, message = 'عُدّلت المسودة.') => run(async () => {
  await call('updateTemplate', { ...base(), id, patch: value });
  state.contents.delete(id);
  await load({ keepEdits: true });
}, message);

function templatesPage() {
  const { templates, bundled } = state.data;
  const picker = h('input', { type: 'file', multiple: true, accept: '.json,.zip,application/json,application/zip', hidden: true, onchange: (event) => upload(event.target.files) });
  const drop = h('div', { className: 'drop', ondragover: (event) => { event.preventDefault(); drop.classList.add('over'); }, ondragleave: () => drop.classList.remove('over'),
    ondrop: (event) => { event.preventDefault(); drop.classList.remove('over'); upload(event.dataTransfer.files); } },
  h('p', null, 'ملفات JSON أو حزمة ZIP، حتى 100 تصميم.'), h('p', { className: 'small' }, 'صورة بنفس اسم الملف داخل ZIP تصبح صورته المصغرة. الملفات بيانات فقط ولا تُشغّل أبدًا.'), button('اختيار ملفات', () => picker.click(), 'filled'), picker);
  const filters = [['all', 'الكل'], ['home', 'الشاشة الرئيسية'], ['lock', 'شاشة القفل'], ...Object.entries(labels.statuses)];
  const shown = templates.filter((item) => state.filter === 'all' || item.place === state.filter || item.status === state.filter);
  return [
    drop,
    h('section', null, h('h2', null, 'قوالبي'), h('div', { className: 'chips', role: 'group', 'aria-label': 'تصفية' }, filters.map(([id, name]) => h('button', {
      type: 'button', className: 'chip', id: `filter-${id}`, 'aria-pressed': String(state.filter === id), onclick: () => { state.filter = id; render(); } }, name))),
      shown.length ? h('div', { className: 'templates' }, shown.map(card)) : h('p', { className: 'empty' }, templates.length ? 'لا شيء بهذه التصفية.' : 'لا قوالب بعد. ارفع ملفًا للبدء.')),
    h('section', null, h('h2', null, 'قوالب التطبيق المدمجة'), h('p', { className: 'small' }, '«مخفية» لا تُعرض وتبقى الويدجات الموضوعة. «موقوفة» لا تُرسم أيضًا من المكتبة. التصاميم المحفوظة تعمل دائمًا.'),
      h('details', null, h('summary', null, `عرض ${bundled.length} قالبًا`), h('div', { className: 'list' }, bundled.map((item) => h('div', { className: 'row' },
        h('div', { className: 'grow' }, h('h3', null, item.name.ar, ' ', item.access === 'pro' && badge('Pro')), h('p', { className: 'mono ltr' }, item.id)), marks(item.id, Object.keys(labels.lists))))))),
  ];
}

/** Which of the configuration's lists a template is in. */
const marks = (id, names) => h('div', { className: 'chips' }, names.map((name) => {
  const list = state.config.templates[name];
  const isIn = list.includes(id);
  return h('button', { type: 'button', className: 'chip', id: `mark-${name}-${id}`, 'aria-pressed': String(isIn),
    onclick: () => edit((config) => { config.templates[name] = isIn ? list.filter((item) => item !== id) : [...list, id]; }) }, labels.lists[name]);
}));

function card(item) {
  const picture = h('div', { className: 'picture' });
  if (item.thumbnail) picture.append(h('img', { src: item.thumbnail, alt: '' })); else drawPreview(item.id, picture);
  const isLiveOn = !state.data.liveConfig.templates.disabled.includes(item.id);
  return h('article', { className: 'template' }, picture,
    h('div', null, h('h3', null, item.name.ar || item.name.en), h('p', { className: 'mono ltr' }, item.id), h('p', { className: 'small' }, `${item.place === 'lock' ? 'شاشة القفل' : 'الشاشة الرئيسية'} — ${item.sizes.join('، ')}`)),
    field('الحالة', select(Object.entries(labels.statuses), item.status, (status) => patch(item.id, { status }), { id: `status-${item.id}` })),
    field('الخطة', select([['free', 'مجاني'], ['pro', 'Pro']], item.access, (access) => patch(item.id, { access }), { id: `access-${item.id}` })),
    h('details', null, h('summary', null, 'الأقسام'), h('div', { className: 'chips' }, Object.entries(labels.topics).map(([id, name]) => {
      const isIn = item.topics.includes(id);
      return h('button', { type: 'button', className: 'chip', 'aria-pressed': String(isIn), onclick: () => patch(item.id, { topics: isIn ? item.topics.filter((topic) => topic !== id) : [...item.topics, id] }) }, name);
    }))),
    marks(item.id, ['featured', 'recommended']),
    h('div', { className: 'actions' }, button('تعديل', () => editTemplate(item)), button('صورة', () => pickThumbnail(item.id)), button('أعلى', () => patch(item.id, { order: item.order - 2 }, 'تغيّر الترتيب.'), 'text', { 'aria-label': `نقل ${item.name.ar} لأعلى` }),
      button('أسفل', () => patch(item.id, { order: item.order + 2 }, 'تغيّر الترتيب.'), 'text', { 'aria-label': `نقل ${item.name.ar} لأسفل` }),
      button(isLiveOn ? 'إيقاف فوري' : 'تشغيل فوري', () => emergency('template', item.id, item.name.ar, isLiveOn), 'outlined')));
}

async function content(id) {
  if (!state.contents.has(id)) state.contents.set(id, call('template', { env: state.env, id }).then((item) => item.json));
  return state.contents.get(id);
}

function drawPreview(id, box) {
  // Only cards that come into view ask for their file.
  new IntersectionObserver((entries, observer) => {
    if (!entries.some((entry) => entry.isIntersecting)) return;
    observer.disconnect();
    content(id).then((json) => box.replaceChildren(preview(JSON.parse(json)))).catch(() => { state.contents.delete(id); box.replaceChildren(h('p', { className: 'small' }, 'لا توجد معاينة')); });
  }).observe(box);
}

async function editTemplate(item) {
  const json = await run(() => content(item.id));
  if (!json) return;
  const area = h('textarea', { className: 'code', spellcheck: false, value: JSON.stringify(JSON.parse(json), null, 2), 'aria-label': 'JSON' });
  const picture = h('div', { className: 'picture' }, preview(JSON.parse(json)));
  area.addEventListener('change', () => { try { picture.replaceChildren(preview(JSON.parse(area.value))); } catch { picture.replaceChildren(h('p', { className: 'error' }, 'JSON غير صالح')); } });
  const done = await dialog(`تعديل ${item.name.ar}`, h('div', { className: 'panel' }, picture, h('p', { className: 'small' }, 'معاينة تقريبية. الشكل النهائي يرسمه التطبيق.'), area),
    { submit: () => call('updateTemplate', { ...base(), id: item.id, patch: { json: area.value } }), label: 'حفظ في المسودة' });
  if (done) { state.contents.delete(item.id); await run(() => load({ keepEdits: true }), 'عُدّلت المسودة.'); }
}

function pickThumbnail(id) {
  h('input', { type: 'file', accept: 'image/png,image/jpeg,image/webp', onchange: async (event) => {
    const [file] = event.target.files;
    if (!file) return;
    if (file.size > 100_000) return toast('الصورة أكبر من 100 كيلوبايت.');
    await patch(id, { thumbnail: await readFile(file) }, 'أُضيفت الصورة.');
  } }).click();
}

// MARK: History

function historyPage() {
  const { versions, audit, live } = state.data;
  return [
    h('section', null, h('h2', null, 'النسخ'), versions.length ? h('div', { className: 'list' }, versions.map((item) => h('div', { className: 'row' },
      h('div', { className: 'grow' }, h('h3', null, `${item.revision} — ${labels.kinds[item.kind]}${item.from ? ` (${item.from})` : ''}`), h('p', { className: 'small' }, `${labels.when(item.at)} — `, h('span', { className: 'ltr' }, item.actor)), item.note && h('p', { className: 'small' }, item.note), item.error && h('p', { className: 'error ltr' }, item.error)),
      item.revision === live ? badge('المنشورة', 'good') : item.status === 'failed' ? badge('فشلت', 'bad') : item.status === 'live' ? button('رجوع إليها', () => rollback(item), 'outlined', { 'aria-label': `رجوع إلى النسخة ${item.revision}` }) : badge('لم تكتمل')))) : h('p', { className: 'empty' }, 'لم يُنشر شيء بعد.')),
    h('section', null, h('h2', null, 'سجل العمليات'), h('p', { className: 'small' }, 'كل البيئات، آخر 100 عملية.'), audit.length ? h('div', { className: 'list' }, audit.map((item) => h('details', { className: 'row' },
      h('summary', null, `${labels.audit[item.action] ?? item.action} — ${labels.environmentName[item.env] ?? item.env} — ${labels.when(item.at)}`), h('p', { className: 'small ltr' }, item.actor), h('p', { className: 'mono ltr' }, item.detail)))) : h('p', { className: 'empty' }, 'لا عمليات بعد.')),
  ];
}
