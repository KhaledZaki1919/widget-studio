// node admin/scripts/set-admin.mjs <project-id> <email> [remove]
// Gives or removes the administrator claim. Run by the owner, signed in with `gcloud auth application-default login`.
import { createRequire } from 'node:module';
const require = createRequire(new URL('../functions/package.json', import.meta.url));
const { initializeApp, applicationDefault } = require('firebase-admin/app');
const { getAuth } = require('firebase-admin/auth');

const [projectId, email, mode] = process.argv.slice(2);
if (!projectId || !email) throw new Error('usage: node admin/scripts/set-admin.mjs <project-id> <email> [remove]');
initializeApp({ projectId, credential: applicationDefault() });
const auth = getAuth();
const user = await auth.getUserByEmail(email);
const { admin: _, ...claims } = user.customClaims ?? {};
await auth.setCustomUserClaims(user.uid, mode === 'remove' ? claims : { ...claims, admin: true });
await auth.revokeRefreshTokens(user.uid);
console.log(mode === 'remove' ? 'Administrator removed.' : `Administrator set. Second factor enrolled: ${user.multiFactor?.enrolledFactors?.length ? 'yes' : 'no, the dashboard asks for it at the first sign-in'}.`);
