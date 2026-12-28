// Template files: checked as data against the app's own schemas and capability catalog, never run (ADR-053).
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import Ajv2020 from 'ajv/dist/2020.js';
import { unzipSync } from 'fflate';

export const limits = { file: 200_000, zip: 5_000_000, files: 100, unpacked: 10_000_000, thumbnail: 100_000, templates: 300 };
export const topics = ['clock', 'calendar', 'weather', 'battery', 'music', 'health', 'productivity', 'photos', 'interactive', 'prayer', 'more'];
export const statuses = ['draft', 'published', 'hidden', 'disabled', 'archived'];
export const lockFamilies = ['circular', 'rectangular', 'inline'];

const load = (name) => JSON.parse(readFileSync(new URL(`../spec/${name}`, import.meta.url), 'utf8'));
const catalog = load('capabilities.json');
export const bundled = load('bundled.json');
const bindings = new Set(catalog.bindings);
const actions = new Set(catalog.actions);

/** The AI schema asks a model to write every key, null when unused. A file may leave those out, as the app allows. */
function relaxed(schema) {
  if (Array.isArray(schema)) return schema.map(relaxed);
  if (schema === null || typeof schema !== 'object') return schema;
  const copy = Object.fromEntries(Object.entries(schema).map(([key, value]) => [key, relaxed(value)]));
  if (Array.isArray(copy.required) && copy.properties) {
    copy.required = copy.required.filter((key) => ['type', 'frame', 'layers', 'family', 'background', 'name'].includes(key) && !acceptsNull(schema.properties[key]));
  }
  delete copy.additionalProperties;
  return copy;
}
const acceptsNull = (schema) => Array.isArray(schema?.type) ? schema.type.includes('null') : (schema?.anyOf ?? []).some((item) => item.type === 'null');

/** The schema file describes each key once, but several layers use the same key differently. The app's validator is the
 * judge of those details; here they only must not be refused wrongly (every bundled template is a test case). */
function widened(schema) {
  const copy = structuredClone(schema);
  const layer = copy.$defs.layer.properties;
  layer.mask.enum.push('rect', 'roundedRect');
  for (const name of ['rows', 'ticks']) layer[name] = { anyOf: [layer[name], { type: 'integer', minimum: 0, maximum: 400 }] };
  layer.fill = { anyOf: [layer.fill, { type: 'object' }] };
  copy.$defs.color = { type: 'string', maxLength: 200, pattern: `(${copy.$defs.color.pattern})|^\\{\\{.+\\}\\}$` };
  copy.$defs.localizedPair = { anyOf: [copy.$defs.localizedPair, { type: 'string', maxLength: 200 }] };
  copy.properties.category.enum.push('tasks', 'data', 'lock');
  copy.properties.layers.maxItems = 100;
  copy.properties.fields.items.properties.type = { type: 'string', maxLength: 40 };
  return copy;
}

const ajv = new Ajv2020({ allErrors: false, strict: false });
const checkSpec = ajv.compile(widened(load('widget-spec.schema.json')));
const checkAI = ajv.compile(relaxed(load('ai.schema.json')));

const key = '[A-Za-z][A-Za-z0-9_]*';
const parametric = new RegExp(`^(field\\.${key}|days\\.${key}|tz\\.${key}\\.time|app\\.${key}\\.icon|stock\\.${key}\\.(price|change|changePct|series)|feed\\.${key}\\.(value|title|title2|title3))$`);

function* strings(value) {
  if (typeof value === 'string') yield value;
  else if (value && typeof value === 'object') for (const item of Object.values(value)) yield* strings(item);
}
function* objects(value) {
  if (!value || typeof value !== 'object') return;
  if (!Array.isArray(value)) yield value;
  for (const item of Object.values(value)) yield* objects(item);
}

export const digest = (text) => createHash('sha256').update(text, 'utf8').digest('hex');

export class TemplateError extends Error {}

const slug = (value) => value.toLowerCase().replace(/^remote\./, '').replace(/[^a-z0-9._-]+/g, '-').replace(/^[-.]+|[-.]+$/g, '').slice(0, 50);
export const isRemoteID = (id) => typeof id === 'string' && /^remote\.[a-z0-9][a-z0-9._-]{0,56}$/.test(id);

/** One template file: its id, name, sizes and canonical text, or a TemplateError with the reason. */
export function readTemplate(text, fileName = '') {
  if (typeof text !== 'string' || Buffer.byteLength(text) > limits.file) throw new TemplateError(`larger than ${limits.file / 1000} KB`);
  let spec;
  try { spec = JSON.parse(text.replace(/^\uFEFF/, '')); } catch { throw new TemplateError('not valid JSON'); }
  if (!spec || typeof spec !== 'object' || Array.isArray(spec)) throw new TemplateError('must be one JSON object, one widget per file');
  const isSpec = 'schemaVersion' in spec;
  const check = isSpec ? checkSpec : checkAI;
  if (!check(spec)) {
    const [error] = check.errors;
    throw new TemplateError(`${error.instancePath || '/'} ${error.message}${error.params?.allowedValues ? ': ' + error.params.allowedValues.slice(0, 12).join(', ') : ''}`);
  }
  for (const value of strings(spec)) {
    for (const [, raw] of value.matchAll(/\{\{(.*?)\}\}/gs)) {
      // "$value" stands for the state's own value inside state variants.
      if (raw.trim() !== '$value' && !bindings.has(raw.trim()) && !parametric.test(raw.trim())) throw new TemplateError(`unsupported live value {{${raw.slice(0, 60)}}}`);
    }
  }
  for (const item of objects(spec.layers.concat(Object.values(spec.sizes ?? {})))) {
    if (item.type === 'button' && !actions.has(item.action)) throw new TemplateError(`unsupported action ${String(item.action).slice(0, 60)}`);
  }
  const name = typeof spec.name === 'string' ? { en: spec.name, ar: spec.name } : { en: spec.name?.en ?? '', ar: spec.name?.ar ?? spec.name?.en ?? '' };
  const base = slug(isSpec ? spec.id : '') || slug(fileName.split('/').pop().replace(/\.json$/i, '')) || slug(name.en);
  if (!base) throw new TemplateError('needs an id or a file name in Latin letters');
  const id = 'remote.' + base;
  if (!isRemoteID(id)) throw new TemplateError('its id can\'t be used');
  const json = JSON.stringify(spec);
  const isLock = lockFamilies.includes(spec.family);
  const sizes = [...new Set([spec.family, ...Object.keys(spec.sizes ?? {})])];
  return { id, name, family: spec.family, place: isLock ? 'lock' : 'home', sizes, category: spec.category ?? null, json, sha256: digest(json) };
}

/** A small PNG, JPEG or WebP picture as a data URL; SVG and anything else is refused. */
export function thumbnailURL(bytes) {
  if (bytes.length > limits.thumbnail) throw new TemplateError(`picture larger than ${limits.thumbnail / 1000} KB`);
  const head = Buffer.from(bytes.subarray(0, 12)).toString('latin1');
  const type = head.startsWith('\x89PNG\r\n\x1a\n') ? 'png' : head.startsWith('\xff\xd8\xff') ? 'jpeg' : head.startsWith('RIFF') && head.endsWith('WEBP') ? 'webp' : null;
  if (!type) throw new TemplateError('the picture must be PNG, JPEG or WebP');
  return `data:image/${type};base64,${Buffer.from(bytes).toString('base64')}`;
}

/** The JSON files of a ZIP and the pictures named like them. Limits are checked on the declared sizes, before unpacking. */
export function readZip(bytes) {
  if (bytes.length > limits.zip) throw new TemplateError(`ZIP larger than ${limits.zip / 1e6} MB`);
  let count = 0, total = 0;
  const skipped = [];
  const isPicture = (name) => /\.(png|jpe?g|webp)$/i.test(name);
  let files;
  try {
    files = unzipSync(bytes, {
      filter: (file) => {
        const base = file.name.split('/').pop();
        if (!base || base.startsWith('.') || file.name.startsWith('__MACOSX/')) return false;
        if (++count > limits.files * 2) throw new TemplateError(`more than ${limits.files} designs`);
        const isJSON = /\.json$/i.test(base);
        if (!isJSON && !isPicture(base)) { skipped.push({ file: file.name, reason: 'not a JSON file or a picture' }); return false; }
        if (file.originalSize > (isJSON ? limits.file : limits.thumbnail)) { skipped.push({ file: file.name, reason: 'too large' }); return false; }
        total += file.originalSize;
        if (total > limits.unpacked) throw new TemplateError('unpacks to too much data');
        return true;
      },
    });
  } catch (error) {
    throw error instanceof TemplateError ? error : new TemplateError('not a readable ZIP file');
  }
  const pictures = new Map(Object.entries(files).filter(([name]) => isPicture(name)).map(([name, data]) => [name.replace(/\.[^.]+$/, '').toLowerCase(), data]));
  const documents = Object.entries(files).filter(([name]) => /\.json$/i.test(name))
    .map(([name, data]) => ({ file: name, text: Buffer.from(data).toString('utf8'), picture: pictures.get(name.replace(/\.[^.]+$/, '').toLowerCase()) }));
  if (documents.length > limits.files) throw new TemplateError(`more than ${limits.files} designs`);
  return { documents, skipped };
}
