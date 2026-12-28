import assert from 'node:assert/strict';
import { generateKeyPairSync, sign } from 'node:crypto';
import { test } from 'node:test';
import { RewardError, RewardService, rewardedUnit } from '../functions/lib/reward.js';

const now = 1_800_000_000_000;
const claim = '0F8FAD5B-D9CB-469F-A165-70867728950E';
const pair = generateKeyPairSync('ec', { namedCurve: 'P-256' });
const keys = { keys: [{ keyId: 77, base64: pair.publicKey.export({ format: 'der', type: 'spki' }).toString('base64') }] };

/** Signed the way Google does: the decoded query before `signature`. */
const callback = (change = {}, { privateKey = pair.privateKey, keyID = 77 } = {}) => {
  const values = { ad_network: '5450213213286189855', ad_unit: rewardedUnit, custom_data: claim, reward_amount: '1', reward_item: 'Pro template', timestamp: String(now - 5000), transaction_id: '18fa792de1bca816048293fc71035638', ...change };
  const query = Object.entries(values).filter(([, value]) => value !== null).map(([key, value]) => `${key}=${encodeURIComponent(value)}`).join('&');
  return `${query}&signature=${sign('sha256', Buffer.from(decodeURIComponent(query)), privateKey).toString('base64url')}&key_id=${keyID}`;
};

/** Just enough of Firestore for one transaction at a time. */
const memory = () => {
  const docs = new Map();
  return { docs, doc: (path) => path, runTransaction: (work) => work({ getAll: async (...refs) => refs.map((ref) => ({ exists: docs.has(ref) })), create: (ref, value) => { assert.ok(!docs.has(ref)); docs.set(ref, value); } }) };
};
const service = (options = {}) => { const db = memory(); return { db, service: new RewardService({ db, fetchKeys: async () => keys, now: () => now, ...options }) }; };
const refuses = (work, status) => assert.rejects(work, (error) => error instanceof RewardError && error.status === status);

test('a signed reward is stored once', async () => {
  const { db, service: rewards } = service();
  assert.equal(await rewards.receive(callback()), 'stored');
  assert.deepEqual(JSON.parse(db.docs.get(`rewardClaims/${claim}`).json), { claim, at: now });
  assert.equal(await rewards.receive(callback()), 'duplicate');
  // The same view can't pay for a second claim, nor a second view for the same one.
  assert.equal(await rewards.receive(callback({ custom_data: claim.replace('0F', '1F') })), 'duplicate');
  assert.equal(await rewards.receive(callback({ transaction_id: 'ffffffffffffffff' })), 'duplicate');
  assert.equal(db.docs.size, 2);
});

test('anything not signed by Google is refused', async () => {
  const { db, service: rewards } = service();
  const good = callback();
  await refuses(rewards.receive(good.replace('reward_amount=1', 'reward_amount=9')), 403);
  await refuses(rewards.receive(good.replace(claim, claim.replace('0F', '1F'))), 403);
  await refuses(rewards.receive(callback({}, { privateKey: generateKeyPairSync('ec', { namedCurve: 'P-256' }).privateKey })), 403);
  await refuses(rewards.receive(callback({}, { keyID: 78 })), 403);
  await refuses(rewards.receive(good.replace(/signature=[^&]+/, 'signature=AAAA')), 403);
  await refuses(rewards.receive(good.replace(/&signature=.*/, '')), 400);
  await refuses(rewards.receive(`${good}&custom_data=${claim}`), 400);
  await refuses(rewards.receive(''), 400);
  await refuses(rewards.receive(callback({ timestamp: String(now - 2 * 86400_000) })), 400);
  await refuses(rewards.receive(callback({ timestamp: null })), 400);
  assert.equal(db.docs.size, 0);
});

test('test calls and other ad units store nothing', async () => {
  const { db, service: rewards } = service();
  assert.equal(await rewards.receive(callback({ ad_unit: '1234567890' })), 'ignored');
  assert.equal(await rewards.receive(callback({ custom_data: null })), 'ignored');
  assert.equal(await rewards.receive(callback({ custom_data: '../state/production' })), 'ignored');
  assert.equal(db.docs.size, 0);
});

test('keys are asked for rarely', async () => {
  let asked = 0;
  const { service: rewards } = service({ fetchKeys: async () => { asked += 1; return keys; } });
  await rewards.receive(callback());
  await rewards.receive(callback());
  for (let count = 0; count < 5; count += 1) await refuses(rewards.receive(callback({}, { keyID: 5 })), 403);
  assert.equal(asked, 1);
});
