import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { AccessError, requireAdmin, sessionSeconds } from '../functions/lib/access.js';
import { adRanges, changes, defaults, problems, published, warnings } from '../functions/lib/config.js';
import { parameter, RemoteConfigPublisher } from '../functions/lib/remote.js';
import * as labels from '../web/labels.js';

const vectors = JSON.parse(readFileSync(new URL('../../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/RemoteConfig/vectors.json', import.meta.url), 'utf8'));
const merge = (target, patch) => {
  if (patch === null || typeof patch !== 'object' || Array.isArray(patch)) return patch;
  const result = target && typeof target === 'object' && !Array.isArray(target) ? { ...target } : {};
  for (const [key, value] of Object.entries(patch)) if (value === null) delete result[key]; else result[key] = merge(result[key], value);
  return result;
};

test('the shared rules', () => {
  for (const { name, ok, patch } of vectors.cases) {
    // The backend also wants every section complete, so the base is filled with the defaults.
    const config = merge(merge(defaults(), vectors.base), patch);
    assert.equal(problems(config).length === 0, ok, `${name}: ${JSON.stringify(problems(config))}`);
  }
});

test('launch defaults: monetization off, features on', () => {
  const config = defaults();
  assert.deepEqual(problems(config), []);
  assert.ok(!config.ads.enabled && !config.paywall.launchPrompt && config.update.mode === 'off');
  assert.ok(Object.values(config.features).every((rule) => rule.enabled && rule.rollout === 100));
  assert.deepEqual(warnings(config, new Set()), []);
});

test('ads: launch values and warnings', () => {
  const ads = (change) => merge(defaults(), { ads: change });
  assert.deepEqual(defaults().ads, { enabled: false, native: false, rewarded: false, interstitial: false, nativeInterval: 15, nativeMaxPerSession: 2,
    interstitialMaxPerSession: 1, interstitialCooldownSeconds: 900, rewardedHours: 24, rewardedServerCheck: false, rollout: 0 });
  assert.deepEqual(labels.adRanges, adRanges);
  assert.deepEqual(warnings(ads({ enabled: true, native: true }), new Set()), ['adsIdle']);
  assert.deepEqual(warnings(ads({ enabled: true, rollout: 100 }), new Set()), ['adsIdle']);
  assert.deepEqual(warnings(ads({ enabled: true, native: true, interstitial: true, rollout: 5 }), new Set()), ['ads:5', 'interstitial']);
  assert.ok(problems(ads({ everyMinutes: 60 })).some((item) => item.path === 'ads.everyMinutes'));
});

test('unknown and missing parts are refused', () => {
  assert.ok(problems({ ...defaults(), membership: 'pro' }).some((item) => item.path === 'membership'));
  const { limits: _, ...rest } = defaults();
  assert.ok(problems(rest).some((item) => item.path === 'limits'));
  assert.ok(problems(null).length && problems([]).length);
});

test('changes and warnings', () => {
  const config = merge(defaults(), { limits: { freeDesigns: 3 }, templates: { featured: ['remote.gone'] } });
  assert.deepEqual(changes(defaults(), config).map((item) => item.path), ['limits.freeDesigns', 'templates.featured']);
  assert.deepEqual(warnings(config, new Set()), ['freeDesigns', 'unknown:remote.gone']);
  assert.equal(published(config, 'testflight', 4, { revision: 0, sha256: '' }).revision, 4);
});

test('only administrators with a second factor', async () => {
  const now = 1_800_000_000_000;
  const time = now / 1000;
  const auth = (token) => ({ uid: 'u', token: { admin: true, auth_time: time - 60, firebase: { sign_in_second_factor: 'totp' }, ...token } });
  const user = (change) => async () => ({ email: 'a@b.c', customClaims: { admin: true }, multiFactor: { enrolledFactors: [{}] }, ...change });
  const refused = (value, account, code, options) => assert.rejects(requireAdmin(value, account, { now, ...options }), (error) => error instanceof AccessError && error.code === code);
  assert.deepEqual(await requireAdmin(auth(), user(), { now }), { uid: 'u', email: 'a@b.c' });
  await refused(undefined, user(), 'unauthenticated');
  await refused(auth({ admin: undefined }), user(), 'permission-denied');
  await refused(auth({ admin: 'true' }), user(), 'permission-denied');
  await refused(auth({ firebase: {} }), user(), 'failed-precondition');
  await refused(auth(), user({ multiFactor: undefined }), 'failed-precondition');
  await refused(auth({ auth_time: time - sessionSeconds - 1 }), user(), 'unauthenticated');
  // A token that is still valid, of an account that lost the role, was disabled or signed out everywhere.
  await refused(auth(), user({ customClaims: {} }), 'permission-denied');
  await refused(auth(), user({ disabled: true }), 'permission-denied');
  await refused(auth(), user({ tokensValidAfterTime: new Date(now).toUTCString() }), 'unauthenticated');
  await requireAdmin(auth({ firebase: {} }), user({ multiFactor: undefined }), { now, isEmulator: true });
});

test('Remote Config: other parameters stay, a conflict is read again', async () => {
  let conflicts = 1;
  const server = { parameters: { other: { defaultValue: { value: 'x' } } } };
  const publisher = new RemoteConfigPublisher({
    getTemplate: async () => structuredClone(server),
    validateTemplate: async (template) => template,
    publishTemplate: async (template) => {
      if (conflicts-- > 0) throw Object.assign(new Error('ETag mismatch'), { code: 'remote-config/failed-precondition' });
      Object.assign(server, template);
    },
  });
  assert.equal(await publisher.revision('production'), 0);
  await publisher.publish('production', '{"revision":7}', 'publish 7');
  assert.equal(await publisher.revision('production'), 7);
  assert.equal(await publisher.revision('testflight'), 0);
  assert.equal(server.parameters.other.defaultValue.value, 'x');
  assert.ok(server.parameters[parameter('production')]);
});
