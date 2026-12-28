// The whole publishing path against the Firestore emulator.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { beforeEach, test } from 'node:test';
import { digest } from '../functions/lib/templates.js';
import { generateKeyPairSync, sign } from 'node:crypto';
import { RewardService, rewardedUnit } from '../functions/lib/reward.js';
import { AdminService, Refusal } from '../functions/lib/service.js';

const require = createRequire(new URL('../functions/package.json', import.meta.url));
const { initializeApp } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');
const { strToU8, zipSync } = require('fflate');
assert.ok(process.env.FIRESTORE_EMULATOR_HOST, 'run inside the emulator');
initializeApp({ projectId: 'demo-service' });
const db = getFirestore();
const actor = { uid: 'owner', email: 'owner@example.com' };
const templates = new URL('../../ios/WidgetKitCore/Sources/WidgetKitCore/Resources/Templates/', import.meta.url);
const clock = readFileSync(new URL('mono.clock.digital.json', templates), 'utf8');
const base64 = (value) => Buffer.from(value).toString('base64');
const named = (id, color = '@bg') => JSON.stringify({ ...JSON.parse(clock), id, background: { type: 'solid', color } });

class FakeRemote {
  live = {}; failure = null; afterwards = null;
  async revision(env) { return this.live[env] ? JSON.parse(this.live[env]).revision : 0; }
  async publish(env, text) {
    if (this.failure) throw new Error(this.failure);
    this.live[env] = text;
    if (this.afterwards) throw new Error(this.afterwards);
  }
  document(env) { return JSON.parse(this.live[env]); }
}
let remote, service, clockNow;
beforeEach(async () => {
  await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/demo-service/databases/(default)/documents`, { method: 'DELETE' });
  remote = new FakeRemote();
  clockNow = 1_800_000_000_000;
  service = new AdminService({ db, remote, now: () => (clockNow += 1) });
});
const refuses = (work, code) => assert.rejects(work, (error) => error instanceof Refusal && error.code === code);
const view = (env = 'testflight') => service.overview(env);
const publish = async (env = 'testflight') => service.publish(env, (await view(env)).draftVersion, 'PUBLISH', 'note', actor);
const save = async (change, env = 'testflight') => {
  const { config, draftVersion } = await view(env);
  change(config);
  return service.saveDraft(env, draftVersion, config, actor);
};
const upload = async (files, env = 'testflight') => service.upload(env, (await view(env)).draftVersion, files.map(([name, data]) => ({ name, data: base64(data) })), actor);

test('draft, publish, rollback: each a higher revision', async () => {
  await save((config) => { config.limits.freeDesigns = 9; });
  assert.equal(remote.live.testflight, undefined, 'a draft is not visible');
  assert.deepEqual((await view()).changes.map((item) => item.path), ['limits.freeDesigns']);
  await refuses(service.publish('testflight', 1, 'yes', '', actor), 'failed-precondition');
  await refuses(service.publish('testflight', 0, 'PUBLISH', '', actor), 'aborted');
  assert.equal((await publish()).revision, 1);
  assert.equal(remote.document('testflight').limits.freeDesigns, 9);
  assert.equal(remote.live.production, undefined, 'environments are separate');

  await save((config) => { config.limits.freeDesigns = 20; });
  assert.equal((await publish()).revision, 2);
  await refuses(service.rollback('testflight', 1, 1, 'ROLLBACK', actor), 'aborted');
  await refuses(service.rollback('testflight', 7, 2, 'ROLLBACK', actor), 'not-found');
  assert.equal((await service.rollback('testflight', 1, 2, 'ROLLBACK', actor)).revision, 3);
  assert.equal(remote.document('testflight').limits.freeDesigns, 9);
  assert.equal(remote.document('testflight').revision, 3);
  const now = await view();
  assert.equal(now.config.limits.freeDesigns, 9);
  assert.deepEqual(now.changes, []);
  assert.deepEqual(now.versions.map((item) => [item.revision, item.status, item.kind]), [[3, 'live', 'rollback'], [2, 'live', 'publish'], [1, 'live', 'publish']]);
  assert.deepEqual(now.audit.map((item) => item.action), ['rollback', 'publish', 'draft.save', 'publish', 'draft.save']);
});

test('invalid drafts and two editors', async () => {
  const { config } = await view();
  await refuses(service.saveDraft('testflight', 0, { ...config, limits: { freeDesigns: 0 } }, actor), 'invalid-argument');
  await service.saveDraft('testflight', 0, config, actor);
  await refuses(service.saveDraft('testflight', 0, config, actor), 'aborted');
  await refuses(service.saveDraft('staging', 0, config, actor), 'invalid-argument');
});

test('templates: upload, publish, edit, disable, archive, roll back', async () => {
  const pack = zipSync({ 'a.json': strToU8(named('sun')), 'bad.json': strToU8('{"schemaVersion":1}') });
  const result = await upload([['moon.json', named('moon')], ['pack.zip', pack]]);
  assert.deepEqual(result.added.sort(), ['remote.moon', 'remote.sun']);
  assert.deepEqual(result.refused.map((item) => item.file), ['bad.json']);
  const patch = async (id, value) => service.updateTemplate('testflight', (await view()).draftVersion, id, value, actor);
  await patch('remote.moon', { status: 'published', topics: ['clock'], access: 'pro' });
  await publish();
  const read = async (path) => (await db.doc(path).get()).data()?.json;
  const first = remote.document('testflight').library;
  const text = await read(`libraryIndexes/testflight-${first.revision}`);
  assert.equal(digest(text), first.sha256);
  const index = JSON.parse(text);
  assert.deepEqual(index.templates.map((item) => [item.id, item.status, item.access]), [['remote.moon', 'published', 'pro']]);
  assert.equal(digest(await read(`templateBlobs/${index.templates[0].sha256}`)), index.templates[0].sha256);
  const sun = (await view()).templates.find((item) => item.id === 'remote.sun');
  assert.equal(await read(`templateBlobs/${sun.sha256}`), undefined, 'an unpublished file stays private');

  // Only settings changed: the list keeps its revision, so phones download nothing.
  await save((config) => { config.limits.freeDesigns = 6; });
  await publish();
  assert.deepEqual(remote.document('testflight').library, first);

  await patch('remote.moon', { json: named('moon', '@accent'), status: 'hidden' });
  await patch('remote.sun', { status: 'published' });
  await publish();
  const second = remote.document('testflight').library;
  assert.ok(second.revision > first.revision);
  await refuses(patch('remote.moon', { status: 'gone' }), 'invalid-argument');
  await refuses(patch('remote.moon', { json: '{}' }), 'invalid-argument');
  await refuses(patch('mono.clock.digital', { status: 'hidden' }), 'invalid-argument');

  await service.rollback('testflight', 1, 3, 'ROLLBACK', actor);
  const back = await view();
  const status = (id) => back.templates.find((item) => item.id === id).status;
  assert.deepEqual([status('remote.moon'), status('remote.sun')], ['published', 'draft']);
  assert.equal(JSON.parse((await service.template('testflight', 'remote.moon')).json).background.color, '@bg');
  assert.equal(JSON.parse(await read(`libraryIndexes/testflight-${remote.document('testflight').library.revision}`)).templates.length, 1);
});

test('an emergency switch leaves the draft unpublished and is not undone by it', async () => {
  await publish();
  await save((config) => { config.limits.freeDesigns = 50; });
  await refuses(service.emergency('testflight', { target: 'feature', id: 'music', off: true }, '', actor), 'failed-precondition');
  await refuses(service.emergency('testflight', { target: 'feature', id: 'wifi', off: true }, 'NOW', actor), 'invalid-argument');
  await service.emergency('testflight', { target: 'feature', id: 'music', off: true, message: { en: 'Soon', ar: 'قريبًا' } }, 'NOW', actor);
  let live = remote.document('testflight');
  assert.deepEqual(live.features.music, { enabled: false, rollout: 100, message: { en: 'Soon', ar: 'قريبًا' } });
  assert.equal(live.limits.freeDesigns, 5);
  const after = await view();
  assert.equal(after.config.limits.freeDesigns, 50);
  assert.equal(after.config.features.music.enabled, false);
  await service.emergency('testflight', { target: 'template', id: 'mono.media.player', off: true }, 'NOW', actor);
  await service.emergency('testflight', { target: 'feature', id: 'music', off: false }, 'NOW', actor);
  live = remote.document('testflight');
  assert.ok(live.features.music.enabled);
  assert.deepEqual(live.templates.disabled, ['mono.media.player']);
});

test('ads stop at once and start only by publishing', async () => {
  await save((config) => { Object.assign(config.ads, { enabled: true, native: true, rollout: 5 }); });
  await publish();
  assert.ok(remote.document('testflight').ads.enabled);
  await refuses(service.emergency('testflight', { target: 'ads', off: false }, 'NOW', actor), 'invalid-argument');
  await service.emergency('testflight', { target: 'ads', off: true }, 'NOW', actor);
  assert.deepEqual([remote.document('testflight').ads.enabled, remote.document('testflight').ads.rollout], [false, 5]);
  assert.equal((await view()).config.ads.enabled, false);
});

test('a failed release changes nothing, a cut-off one is found again', async () => {
  await publish();
  remote.failure = 'offline';
  await save((config) => { config.limits.freeDesigns = 7; });
  await refuses(publish(), 'unavailable');
  assert.equal(remote.document('testflight').revision, 1);
  let now = await view();
  assert.deepEqual([now.live, now.versions[0].status, now.config.limits.freeDesigns], [1, 'failed', 7]);
  remote.failure = null;
  remote.afterwards = 'answer lost';
  await refuses(publish(), 'unavailable');
  remote.afterwards = null;
  now = await view();
  assert.deepEqual([now.live, now.versions[0].status], [3, 'live'], 'Remote Config has revision 3, so it is recorded');
  assert.equal((await publish()).revision, 4);
});

test('two releases at once', async () => {
  await publish();
  const { draftVersion } = await view();
  const results = await Promise.allSettled([1, 2].map(() => service.publish('testflight', draftVersion, 'PUBLISH', '', actor)));
  assert.ok(results.some((item) => item.status === 'fulfilled'));
  const revisions = (await view()).versions.map((item) => item.revision);
  assert.equal(new Set(revisions).size, revisions.length);
  assert.equal(remote.document('testflight').revision, (await view()).live);
});

test('copying an environment deletes nothing', async () => {
  await upload([['moon.json', named('moon')]]);
  await save((config) => { config.limits.freeDesigns = 8; });
  await upload([['sun.json', named('sun')]], 'production');
  await service.copyDraft('production', (await view('production')).draftVersion, 'testflight', actor);
  const production = await view('production');
  assert.equal(production.config.limits.freeDesigns, 8);
  assert.deepEqual(production.templates.map((item) => item.id).sort(), ['remote.moon', 'remote.sun']);
  assert.ok((await service.template('production', 'remote.moon')).json);
  assert.equal(remote.live.production, undefined);
});

test('rate limits, with emergencies on their own allowance', async () => {
  for (let count = 0; count < 10; count += 1) await service.limit('u', 'release');
  await refuses(service.limit('u', 'release'), 'resource-exhausted');
  await service.limit('u', 'emergency');
  await service.limit('other', 'release');
  for (let count = 0; count < 300; count += 1) await service.limit('u', 'read');
  await refuses(service.limit('u', 'read'), 'resource-exhausted');
  clockNow += 600_001;
  await service.limit('u', 'read');
  await service.limit('u', 'release');
});

test('a reward confirmed twice at the same moment is stored once', async () => {
  const pair = generateKeyPairSync('ec', { namedCurve: 'P-256' });
  const keys = { keys: [{ keyId: 1, base64: pair.publicKey.export({ format: 'der', type: 'spki' }).toString('base64') }] };
  const claim = crypto.randomUUID().toUpperCase();
  const query = `ad_unit=${rewardedUnit}&custom_data=${claim}&timestamp=${Date.now()}&transaction_id=${claim.replaceAll('-', '')}`;
  const url = `${query}&signature=${sign('sha256', Buffer.from(query), pair.privateKey).toString('base64url')}&key_id=1`;
  const rewards = new RewardService({ db, fetchKeys: async () => keys });
  const results = await Promise.all([1, 2, 3].map(() => rewards.receive(url)));
  assert.deepEqual(results.sort(), ['duplicate', 'duplicate', 'stored']);
  assert.equal(JSON.parse((await db.doc(`rewardClaims/${claim}`).get()).data().json).claim, claim);
});
