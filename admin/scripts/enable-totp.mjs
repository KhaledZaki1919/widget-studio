// node admin/scripts/enable-totp.mjs <project-id>
// Allows authenticator apps as a second factor. The project needs Firebase Authentication with Identity Platform.
import { createRequire } from 'node:module';
const require = createRequire(new URL('../functions/package.json', import.meta.url));
const { initializeApp, applicationDefault } = require('firebase-admin/app');
const { getAuth } = require('firebase-admin/auth');

const [projectId] = process.argv.slice(2);
if (!projectId) throw new Error('usage: node admin/scripts/enable-totp.mjs <project-id>');
initializeApp({ projectId, credential: applicationDefault() });
await getAuth().projectConfigManager().updateProjectConfig({
  multiFactorConfig: { state: 'ENABLED', providerConfigs: [{ state: 'ENABLED', totpProviderConfig: { adjacentIntervals: 1 } }] },
});
console.log('Authenticator apps are enabled as a second factor.');
