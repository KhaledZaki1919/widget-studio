// The remote configuration (ADR-053). The rules mirror RemoteConfiguration.swift; both run
// ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/RemoteConfig/vectors.json.
export const environments = ['development', 'testflight', 'production'];
export const features = ['aiCreation', 'externalAI', 'widgetImport', 'widgetExport', 'music', 'shortcuts', 'liveActivity', 'weather', 'health',
  'markets', 'feeds', 'homeTemplates', 'lockTemplates', 'remoteLibrary', 'purchases'];
export const openable = ['bulkImport', 'batchShare', 'premiumDesign', 'advancedStyle'];
export const templateLists = ['hidden', 'disabled', 'featured', 'recommended'];

const text = () => ({ en: '', ar: '' });

/** What the owner edits: everything but schemaVersion, environment, revision and library, which publishing sets. */
export function defaults() {
  return {
    features: Object.fromEntries(features.map((name) => [name, { enabled: true, rollout: 100 }])),
    limits: { freeDesigns: 5 },
    access: Object.fromEntries(openable.map((name) => [name, 'pro'])),
    ads: { enabled: false, everyMinutes: 60 },
    paywall: { launchPrompt: false, everyDays: 7 },
    templates: { hidden: [], disabled: [], featured: [], recommended: [] },
    maintenance: { active: false, message: text() },
    update: { mode: 'off', notes: text() },
  };
}

const isObject = (value) => value !== null && typeof value === 'object' && !Array.isArray(value);
const isInt = (value, low, high) => Number.isInteger(value) && value >= low && value <= high;
const isVersion = (value) => typeof value === 'string' && /^[0-9]{1,6}(\.[0-9]{1,6}){0,3}$/.test(value);
const isText = (value, max) => isObject(value) && Object.keys(value).length === 2 && ['en', 'ar'].every((key) => typeof value[key] === 'string' && value[key].length <= max);
export const isTemplateID = (value) => typeof value === 'string' && /^[A-Za-z0-9._-]{1,64}$/.test(value);

export function isStoreURL(value) {
  try {
    const url = new URL(value);
    return value.length <= 500 && url.protocol === 'https:' && !url.username && !url.password && !url.port && ['apps.apple.com', 'testflight.apple.com'].includes(url.hostname);
  } catch { return false; }
}

/** Every problem in an editable configuration, as {path, message}. An empty list means it may be published. */
export function problems(config) {
  const found = [];
  const add = (path, message) => found.push({ path, message });
  if (!isObject(config)) return [{ path: '', message: 'not an object' }];
  const section = (name, keys, optional = []) => {
    const value = config[name];
    if (!isObject(value)) { add(name, 'missing'); return null; }
    for (const key of keys) if (!(key in value)) add(`${name}.${key}`, 'missing');
    for (const key of Object.keys(value)) if (!keys.includes(key) && !optional.includes(key)) add(`${name}.${key}`, 'unknown');
    return value;
  };
  const flag = (path, value) => { if (typeof value !== 'boolean') add(path, 'must be true or false'); };
  for (const key of Object.keys(config)) if (!(key in defaults())) add(key, 'unknown');

  const rules = section('features', features);
  for (const [name, rule] of Object.entries(rules ?? {})) {
    if (!isObject(rule)) { add(`features.${name}`, 'not an object'); continue; }
    for (const key of Object.keys(rule)) if (!['enabled', 'rollout', 'minVersion', 'maxVersion', 'message'].includes(key)) add(`features.${name}.${key}`, 'unknown');
    flag(`features.${name}.enabled`, rule.enabled);
    if (!isInt(rule.rollout, 0, 100)) add(`features.${name}.rollout`, 'must be 0 to 100');
    for (const key of ['minVersion', 'maxVersion']) if (key in rule && !isVersion(rule[key])) add(`features.${name}.${key}`, 'must look like 1.2.3');
    if ('message' in rule && !isText(rule.message, 300)) add(`features.${name}.message`, 'needs English and Arabic, up to 300 characters');
  }
  const limits = section('limits', ['freeDesigns']);
  if (limits && !isInt(limits.freeDesigns, 1, 500)) add('limits.freeDesigns', 'must be 1 to 500');
  const access = section('access', openable);
  for (const [name, value] of Object.entries(access ?? {})) if (!['free', 'pro'].includes(value)) add(`access.${name}`, 'must be free or pro');
  const ads = section('ads', ['enabled', 'everyMinutes']);
  if (ads) {
    flag('ads.enabled', ads.enabled);
    if (!isInt(ads.everyMinutes, 5, 10080)) add('ads.everyMinutes', 'must be 5 to 10080');
  }
  const paywall = section('paywall', ['launchPrompt', 'everyDays']);
  if (paywall) {
    flag('paywall.launchPrompt', paywall.launchPrompt);
    if (!isInt(paywall.everyDays, 1, 365)) add('paywall.everyDays', 'must be 1 to 365');
  }
  const templates = section('templates', templateLists);
  for (const name of templateLists) {
    const list = templates?.[name];
    if (templates && (!Array.isArray(list) || list.length > 300 || !list.every(isTemplateID) || new Set(list).size !== list.length)) add(`templates.${name}`, 'must be up to 300 different template ids');
  }
  const maintenance = section('maintenance', ['active', 'message']);
  if (maintenance) {
    flag('maintenance.active', maintenance.active);
    if (!isText(maintenance.message, 300)) add('maintenance.message', 'needs English and Arabic, up to 300 characters');
    else if (maintenance.active && (!maintenance.message.en.trim() || !maintenance.message.ar.trim())) add('maintenance.message', 'write the message in both languages');
  }
  const update = section('update', ['mode', 'notes'], ['latestVersion', 'minimumVersion', 'url']);
  if (update) {
    if (!['off', 'optional', 'critical'].includes(update.mode)) add('update.mode', 'must be off, optional or critical');
    for (const key of ['latestVersion', 'minimumVersion']) if (key in update && !isVersion(update[key])) add(`update.${key}`, 'must look like 1.2.3');
    if (!isText(update.notes, 2000)) add('update.notes', 'needs English and Arabic, up to 2000 characters');
    if ('url' in update && !isStoreURL(update.url)) add('update.url', 'must be an App Store or TestFlight link');
    if (update.mode !== 'off' && !('latestVersion' in update) && !('minimumVersion' in update)) add('update.latestVersion', 'needed for a notice');
    if (update.mode !== 'off' && !('url' in update)) add('update.url', 'needed for a notice');
  }
  return found;
}

/** Choices that are allowed but deserve a second look before publishing. */
export function warnings(config, knownIDs) {
  const list = [];
  if (config.limits.freeDesigns < 5) list.push('freeDesigns');
  if (config.ads.enabled) list.push('ads');
  if (config.paywall.launchPrompt) list.push('launchPrompt');
  if (config.update.mode === 'critical') list.push('critical');
  if (config.update.minimumVersion && config.update.mode !== 'off') list.push('minimumVersion');
  for (const name of features) {
    if (!config.features[name].enabled) list.push(`off:${name}`);
    else if (config.features[name].rollout < 100) list.push(`rollout:${name}`);
  }
  for (const id of new Set(templateLists.flatMap((name) => config.templates[name]))) if (!knownIDs.has(id)) list.push(`unknown:${id}`);
  return list;
}

/** The document the app reads. */
export const published = (config, environment, revision, library) => ({ schemaVersion: 1, environment, revision, ...config, library });

/** Paths whose values differ, for the publishing dialog and the audit log. */
export function changes(before, after, path = '') {
  if (isObject(before) && isObject(after)) {
    return [...new Set([...Object.keys(before), ...Object.keys(after)])].sort().flatMap((key) => changes(before[key], after[key], path ? `${path}.${key}` : key));
  }
  return JSON.stringify(before) === JSON.stringify(after) ? [] : [{ path, before: before ?? null, after: after ?? null }];
}
