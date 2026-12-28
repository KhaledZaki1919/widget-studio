// Sign-in and the one function the dashboard calls. The web config is public by design; access is decided on the server.
import { initializeApp } from 'https://www.gstatic.com/firebasejs/13.5.1/firebase-app.js';
import {
  browserSessionPersistence, connectAuthEmulator, getMultiFactorResolver, initializeAuth, multiFactor, onAuthStateChanged, sendEmailVerification,
  sendPasswordResetEmail, signInWithEmailAndPassword, signOut, TotpMultiFactorGenerator,
} from 'https://www.gstatic.com/firebasejs/13.5.1/firebase-auth.js';
import { connectFunctionsEmulator, getFunctions, httpsCallable } from 'https://www.gstatic.com/firebasejs/13.5.1/firebase-functions.js';

const config = await (await fetch('/__/firebase/init.json')).json();
export const project = config.projectId;
export const isEmulator = project.startsWith('demo-');
const app = initializeApp(config);
// Signed out when the tab closes.
const auth = initializeAuth(app, { persistence: browserSessionPersistence });
const functions = getFunctions(app, 'us-central1');
if (isEmulator) {
  connectAuthEmulator(auth, 'http://127.0.0.1:19099', { disableWarnings: true });
  connectFunctionsEmulator(functions, '127.0.0.1', 15001);
}
const admin = httpsCallable(functions, 'admin', { timeout: 120_000 });

const messages = {
  'resource-exhausted': 'طلبات كثيرة. انتظر قليلًا ثم حاول.', aborted: 'تغيّر شيء من مكان آخر. حدّث الصفحة ثم أعد المحاولة.',
  unauthenticated: 'انتهت الجلسة. سجّل الدخول من جديد.', 'permission-denied': 'هذا الحساب ليس مديرًا.', unavailable: 'لم يُنشر شيء. النسخة الحالية ما زالت تعمل.',
  internal: 'تعذر الوصول إلى الخادم، أو حدث خطأ فيه.',
};
export async function call(action, data = {}) {
  try { return (await admin({ action, ...data })).data; } catch (error) {
    const code = String(error.code ?? '').replace('functions/', '');
    const details = Array.isArray(error.details) ? error.details.map((item) => `${item.path}: ${item.message}`).join(' · ') : '';
    throw Object.assign(new Error([messages[code], code === 'internal' ? '' : details || error.message].filter(Boolean).join(' — ')), { code });
  }
}

export const watch = (handler) => onAuthStateChanged(auth, handler);
export const leave = () => signOut(auth);
export const resetPassword = (email) => sendPasswordResetEmail(auth, email);
export const verifyEmail = () => sendEmailVerification(auth.currentUser);

/** Null when signed in, or a function that finishes with the authenticator's code. */
export async function signIn(email, password) {
  try { await signInWithEmailAndPassword(auth, email, password); return null; } catch (error) {
    if (error.code !== 'auth/multi-factor-auth-required') throw new Error(authMessage(error));
    const resolver = getMultiFactorResolver(auth, error);
    const hint = resolver.hints.find((item) => item.factorId === TotpMultiFactorGenerator.FACTOR_ID);
    if (!hint) throw new Error('العامل الثاني لهذا الحساب غير مدعوم هنا.');
    return async (code) => {
      try { await resolver.resolveSignIn(TotpMultiFactorGenerator.assertionForSignIn(hint.uid, code)); } catch (problem) { throw new Error(authMessage(problem)); }
    };
  }
}

export async function role(user) {
  const { claims } = await user.getIdTokenResult(true);
  return { isAdmin: claims.admin === true, hasSecondFactor: isEmulator || Boolean(claims.firebase?.sign_in_second_factor), isVerified: user.emailVerified };
}

export async function startEnrollment(user) {
  try {
    const secret = await TotpMultiFactorGenerator.generateSecret(await multiFactor(user).getSession());
    return {
      key: secret.secretKey, link: secret.generateQrCodeUrl(user.email, 'Widget Studio Admin'),
      finish: async (code) => {
        try { await multiFactor(user).enroll(TotpMultiFactorGenerator.assertionForEnrollment(secret, code), 'Authenticator'); } catch (error) { throw new Error(authMessage(error)); }
      },
    };
  } catch (error) { throw new Error(authMessage(error)); }
}

function authMessage(error) {
  return {
    'auth/invalid-credential': 'البريد أو كلمة المرور غير صحيحة.', 'auth/user-disabled': 'هذا الحساب موقوف.', 'auth/too-many-requests': 'محاولات كثيرة. انتظر قليلًا.',
    'auth/invalid-verification-code': 'الرمز غير صحيح أو انتهى.', 'auth/network-request-failed': 'لا يوجد اتصال.', 'auth/requires-recent-login': 'سجّل الدخول من جديد ثم أعد المحاولة.',
    'auth/operation-not-allowed': 'تطبيقات المصادقة غير مفعّلة في المشروع. شغّل admin/scripts/enable-totp.mjs.',
  }[error.code] ?? error.message;
}
