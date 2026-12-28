// Copies what the app itself checks templates with into functions/spec (git-ignored, made before every test and deploy),
// so the backend can't drift from the app.
import { mkdirSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../../', import.meta.url));
const resources = root + 'ios/WidgetKitCore/Sources/WidgetKitCore/Resources/';
const out = root + 'admin/functions/spec/';
const read = (path) => JSON.parse(readFileSync(resources + path, 'utf8'));
const write = (name, value) => writeFileSync(out + name, JSON.stringify(value));

mkdirSync(out, { recursive: true });
write('widget-spec.schema.json', read('Spec/widget-spec.v1.schema.json'));
write('ai.schema.json', read('Spec/ai/schema.recreate.json'));
const catalog = read('Spec/capabilities.json');
write('capabilities.json', { bindings: catalog.bindings.map((item) => item.id), actions: catalog.actions.map((item) => item.id) });
const collections = read('Collections/catalog.json').collections;
const bundled = (folder) => readdirSync(resources + folder).filter((name) => name.endsWith('.json')).sort().map((name) => {
  const spec = read(folder + '/' + name);
  const isPro = collections.some((item) => item.access === 'pro' && item.templates.includes(spec.id));
  return { id: spec.id, name: spec.name, family: spec.family, access: isPro ? 'pro' : 'free' };
});
const templates = [...bundled('Templates'), ...bundled('Collections/Templates')];
write('bundled.json', templates);
console.log(`spec: ${catalog.bindings.length} bindings, ${catalog.actions.length} actions, ${templates.length} bundled templates`);

// The same hosting setup for `npm run emulators`, whose services live on this computer.
const admin = root + 'admin/';
const local = readFileSync(admin + 'firebase.json', 'utf8').replace("connect-src 'self'", "connect-src 'self' http://127.0.0.1:19099 http://127.0.0.1:15001");
writeFileSync(admin + 'firebase.emulators.json', local);
