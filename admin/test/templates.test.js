import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { test } from 'node:test';
import { digest, limits, readTemplate, readZip, TemplateError, thumbnailURL } from '../functions/lib/templates.js';

const { strToU8, zipSync } = createRequire(new URL('../functions/package.json', import.meta.url))('fflate');
const resources = new URL('../../ios/WidgetKitCore/Sources/WidgetKitCore/Resources/', import.meta.url);
const file = (path) => readFileSync(new URL(path, resources), 'utf8');
const clock = file('Templates/mono.clock.digital.json');
const refused = (text, pattern, name) => assert.throws(() => readTemplate(text, name), (error) => error instanceof TemplateError && pattern.test(error.message));
const change = (edit) => { const spec = JSON.parse(clock); edit(spec); return JSON.stringify(spec); };
const png = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(40)]);

test('every bundled template passes', () => {
  for (const folder of ['Templates/', 'Collections/Templates/', 'TestSpecs/']) {
    for (const name of readdirSync(new URL(folder, resources)).filter((item) => item.endsWith('.json'))) {
      const made = readTemplate(file(folder + name), name);
      assert.ok(made.id.startsWith('remote.') && made.name.en && made.name.ar, name);
      assert.equal(made.sha256, digest(made.json));
    }
  }
});

test('home and Lock Screen, and the format of Use another AI', () => {
  assert.equal(readTemplate(clock).place, 'home');
  assert.deepEqual(readTemplate(clock).sizes, ['small', 'medium', 'large']);
  const lock = readdirSync(new URL('Templates/', resources)).map((name) => readTemplate(file('Templates/' + name), name)).filter((item) => item.place === 'lock');
  assert.ok(lock.length > 0);
  const made = readTemplate(file('Spec/ai/external_example.json'), 'folder/My Clock.json');
  assert.equal(made.id, 'remote.my-clock');
});

test('bad files are refused with a reason', () => {
  refused('{', /JSON/);
  refused('[]', /one JSON object/);
  refused('{}', /./);
  refused('null', /./);
  refused(' '.repeat(limits.file + 1), /larger/);
  refused(change((spec) => { spec.family = 'huge'; }), /family/);
  refused(change((spec) => { spec.layers[0].type = 'script'; }), /type/);
  refused(change((spec) => { spec.layers[0].value = '{{secret.key}}'; }), /unsupported live value/);
  refused(change((spec) => { spec.layers.push({ type: 'button', action: 'shell.run', frame: { x: 0, y: 0, w: 50, h: 50 } }); }), /action|allowed/);
});

test('ids stay in their own space', () => {
  assert.equal(readTemplate(change((spec) => { spec.id = 'remote.sun'; })).id, 'remote.sun');
  assert.equal(readTemplate(clock).id, 'remote.mono.clock.digital');
});

test('ZIP packages', () => {
  const bytes = zipSync({ 'pack/a.json': strToU8(clock), 'pack/a.png': new Uint8Array(png), 'pack/notes.txt': strToU8('x'), '__MACOSX/pack/a.json': strToU8('x'), 'pack/.hidden.json': strToU8('x') });
  const { documents, skipped } = readZip(bytes);
  assert.deepEqual(documents.map((item) => item.file), ['pack/a.json']);
  assert.ok(thumbnailURL(documents[0].picture).startsWith('data:image/png;base64,'));
  assert.deepEqual(skipped.map((item) => item.file), ['pack/notes.txt']);
  assert.throws(() => readZip(Buffer.from('not a zip')), TemplateError);
  assert.throws(() => readZip(bytes.subarray(0, bytes.length - 30)), TemplateError);
  const many = Object.fromEntries(Array.from({ length: limits.files + 1 }, (_, index) => [`${index}.json`, strToU8('{}')]));
  assert.throws(() => readZip(zipSync(many)), /more than/);
});

test('a ZIP bomb is not unpacked', () => {
  const big = zipSync({ 'a.json': new Uint8Array(30_000_000) });
  assert.ok(big.length < limits.zip);
  assert.deepEqual(readZip(big).skipped, [{ file: 'a.json', reason: 'too large' }]);
  // A header that lies about the size gets no more memory than it declared.
  const lie = Buffer.from(big);
  for (const [signature, offset] of [[0x04034b50, 22], [0x02014b50, 24]]) {
    for (let at = 0; at < lie.length - 30; at += 1) if (lie.readUInt32LE(at) === signature) lie.writeUInt32LE(100, at + offset);
  }
  let result;
  try { result = readZip(lie); } catch (error) { assert.ok(error instanceof TemplateError); return; }
  assert.ok(result.documents.every((item) => item.text.length <= 100));
});

test('pictures', () => {
  assert.throws(() => thumbnailURL(Buffer.from('<svg onload=x>')), TemplateError);
  assert.throws(() => thumbnailURL(Buffer.concat([png, Buffer.alloc(limits.thumbnail)])), TemplateError);
});
