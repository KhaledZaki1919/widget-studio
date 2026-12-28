// Firestore rules, against the emulator: firebase emulators:exec --only firestore "npm run test:emulator"
import { readFileSync } from 'node:fs';
import { after, before, test } from 'node:test';
import { assertFails, assertSucceeds, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import { collection, deleteDoc, doc, getDoc, getDocs, setDoc } from 'firebase/firestore';

let env;
const paths = ['drafts/production', 'state/production', 'versions/production/items/00000001', 'templates/production/items/remote.a', 'contents/abc', 'audit/x', 'rate/u', 'rewardTransactions/abc', 'anything/else'];
before(async () => {
  env = await initializeTestEnvironment({ projectId: 'demo-rules', firestore: { rules: readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8') } });
  await env.withSecurityRulesDisabled(async (context) => {
    for (const path of [...paths, 'libraryIndexes/production-1', 'templateBlobs/abc', 'rewardClaims/abc']) await setDoc(doc(context.firestore(), path), { json: '{}' });
  });
});
after(() => env.cleanup());

const users = () => ({
  visitor: env.unauthenticatedContext().firestore(),
  user: env.authenticatedContext('u').firestore(),
  // Even an administrator goes through the function: a stolen browser session can't write past its checks.
  admin: env.authenticatedContext('a', { admin: true, firebase: { sign_in_second_factor: 'totp' } }).firestore(),
});

test('published files are readable by name, not listable, never writable', async () => {
  for (const db of Object.values(users())) {
    for (const path of ['libraryIndexes/production-1', 'templateBlobs/abc', 'rewardClaims/abc']) {
      await assertSucceeds(getDoc(doc(db, path)));
      await assertFails(getDocs(collection(db, path.split('/')[0])));
      await assertFails(setDoc(doc(db, path), { json: 'x' }));
      await assertFails(deleteDoc(doc(db, path)));
    }
    await assertFails(setDoc(doc(db, 'templateBlobs/new'), { json: 'x' }));
  }
});

test('everything else is closed to every client', async () => {
  for (const db of Object.values(users())) {
    for (const path of paths) {
      await assertFails(getDoc(doc(db, path)));
      await assertFails(setDoc(doc(db, path), { json: 'x' }));
    }
  }
});
