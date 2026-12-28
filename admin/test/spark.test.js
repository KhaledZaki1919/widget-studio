import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import test from 'node:test';
import { defaults } from '../functions/lib/config.js';

const script = fileURLToPath(new URL('../scripts/spark-config.mjs', import.meta.url));
const run = (...args) => spawnSync(process.execPath, [script, ...args], { encoding: 'utf8' });

test('the free-plan document: ads off unless named, checked, and newer each time', () => {
  const plain = JSON.parse(run('production').stdout);
  assert.equal(plain.environment, 'production');
  assert.equal(plain.schemaVersion, 1);
  assert.ok(plain.revision > 1_700_000_000);
  assert.deepEqual(plain.ads, defaults().ads);
  assert.equal(plain.ads.enabled || plain.ads.native || plain.ads.rewarded || plain.ads.interstitial, false);

  const { stdout, stderr } = run('testflight', 'ads.enabled=true', 'ads.rewarded=true', 'ads.rollout=100');
  assert.deepEqual(JSON.parse(stdout).ads, { ...defaults().ads, enabled: true, rewarded: true, rollout: 100 });
  assert.match(stderr, /check: ads:100/);
});

test('the free-plan document refuses what the app would refuse, and what needs the paid plan', () => {
  for (const args of [['store'], ['testflight', 'ads.rollout=101'], ['testflight', 'ads.enabled=yes'], ['testflight', 'ads.unknown=1'],
    ['testflight', 'nothing.here=1'], ['testflight', 'ads'], ['testflight', 'ads.rewardedServerCheck=true']]) {
    const { status, stdout } = run(...args);
    assert.equal(status, 1, args.join(' '));
    assert.equal(stdout, '');
  }
});
