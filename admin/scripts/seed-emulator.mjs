// node admin/scripts/seed-emulator.mjs, while `npm run emulators` runs: a made-up administrator for this computer only.
import { createRequire } from 'node:module';
process.env.FIREBASE_AUTH_EMULATOR_HOST = '127.0.0.1:19099';
const require = createRequire(new URL('../functions/package.json', import.meta.url));
const { initializeApp } = require('firebase-admin/app');
const { getAuth } = require('firebase-admin/auth');

initializeApp({ projectId: 'demo-widget-studio' });
const auth = getAuth();
for (const [email, claims] of [['admin@example.test', { admin: true }], ['visitor@example.test', {}]]) {
  const { uid } = await auth.createUser({ email, password: 'local-only-1234', emailVerified: true });
  await auth.setCustomUserClaims(uid, claims);
}
console.log('Local accounts: admin@example.test and visitor@example.test. The password is in this file.');
