// The configuration without the dashboard, for Firebase's free Spark plan (ADR-055): prints a checked document to paste
// into the console, Remote Config → parameter ws_config_<environment>, type JSON. Nothing is sent anywhere.
//   node admin/scripts/spark-config.mjs testflight
//   node admin/scripts/spark-config.mjs testflight ads.enabled=true ads.native=true ads.rollout=100
// Values not named are the app's own defaults, not what is live now: name every change you want each time.
import { changes, defaults, environments, problems, published, warnings } from '../functions/lib/config.js';

const [environment, ...assignments] = process.argv.slice(2);
const stop = (text) => { console.error(text); process.exit(1); };
if (!environments.includes(environment)) stop(`Name an environment: ${environments.join(', ')}`);

const config = defaults();
for (const text of assignments) {
  const at = text.indexOf('=');
  if (at < 1) stop(`Expected path=value: ${text}`);
  const path = text.slice(0, at).split('.');
  const last = path.pop();
  const parent = path.reduce((value, key) => (value && Object.hasOwn(value, key) ? value[key] : undefined), config);
  if (!parent || typeof parent !== 'object') stop(`Unknown setting: ${text}`);
  const raw = text.slice(at + 1);
  try { parent[last] = JSON.parse(raw); } catch { parent[last] = raw; }
}

const found = problems(config);
// Google's signed reward callback needs a Cloud Function, which the free plan doesn't run: the reward would never open.
if (config.ads?.rewardedServerCheck === true) found.push({ path: 'ads.rewardedServerCheck', message: 'needs the paid plan; keep it false' });
if (found.length) stop(found.map(({ path, message }) => `${path}: ${message}`).join('\n'));

// The app takes only a newer revision than the one it holds; seconds always grow.
const revision = Math.floor(Date.now() / 1000);
for (const { path, after } of changes(defaults(), config)) console.error(`changed: ${path} = ${JSON.stringify(after)}`);
for (const text of warnings(config, new Set())) if (!text.startsWith('unknown:')) console.error(`check: ${text}`);
console.log(JSON.stringify(published(config, environment, revision, { revision: 0, sha256: '' }), null, 2));
