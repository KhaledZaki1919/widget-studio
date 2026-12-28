// Drafts, publishing, rollback, emergency switches and the audit log (ADR-053). Every change of what the app sees is a
// new, higher revision: nothing published is ever edited, and going back is also a step forward.
import { FieldValue } from 'firebase-admin/firestore';
import { changes, defaults, environments, features, isTemplateID, problems, published, warnings } from './config.js';
import { bundled, digest, limits, readTemplate, readZip, statuses, TemplateError, thumbnailURL, topics } from './templates.js';

export class Refusal extends Error {
  constructor(code, message, details) { super(message); this.code = code; this.details = details; }
}

const lockMillis = 3 * 60_000;
/** Calls per window, by kind. Emergencies have their own allowance, so ordinary work can't use it up. */
const rates = { read: [300, 60_000], write: [60, 60_000], release: [10, 600_000], emergency: [20, 600_000] };
const itemFields = ['name', 'family', 'place', 'sizes', 'category', 'sha256', 'status', 'access', 'topics', 'order'];
const plain = (item) => Object.fromEntries(itemFields.map((key) => [key, item[key] ?? null]));
const byOrder = (a, b) => a.order - b.order || (a.id < b.id ? -1 : 1);

export class AdminService {
  /** `remote.publish(environment, text)` puts one configuration into Remote Config. */
  constructor({ db, remote, now = () => Date.now() }) { Object.assign(this, { db, remote, now, reads: new Map() }); }

  draftRef(env) { return this.db.doc(`drafts/${env}`); }
  stateRef(env) { return this.db.doc(`state/${env}`); }
  items(env) { return this.db.collection(`templates/${env}/items`); }
  versions(env) { return this.db.collection(`versions/${env}/items`); }
  versionRef(env, revision) { return this.versions(env).doc(String(revision).padStart(8, '0')); }

  environment(value) {
    if (!environments.includes(value)) throw new Refusal('invalid-argument', 'unknown environment');
    return value;
  }

  async limit(uid, kind) {
    const [most, window] = rates[kind];
    // Reads come in bursts (one per preview): counted in this instance's memory, not in one contended document.
    if (kind === 'read') {
      const seen = this.reads.get(uid);
      const current = seen && this.now() - seen.start < window ? seen : { start: this.now(), count: 0 };
      if (++current.count > most) throw new Refusal('resource-exhausted', 'too many requests, wait a little');
      this.reads.set(uid, current);
      return;
    }
    const ref = this.db.doc(`rate/${uid}`);
    await this.db.runTransaction(async (tx) => {
      const seen = (await tx.get(ref)).data()?.[kind];
      const now = this.now();
      const current = seen && now - seen.start < window ? seen : { start: now, count: 0 };
      if (current.count >= most) throw new Refusal('resource-exhausted', 'too many requests, wait a little');
      tx.set(ref, { [kind]: { start: current.start, count: current.count + 1 } }, { merge: true });
    });
  }

  log(writer, actor, action, env, detail = {}) {
    writer.create(this.db.collection('audit').doc(), { at: this.now(), uid: actor.uid, actor: actor.email ?? '', action, env, detail: JSON.stringify(detail).slice(0, 8000) });
  }

  // Reading

  async overview(env) {
    this.environment(env);
    await this.settle(env);
    const [draft, state, items, versions, audit] = await Promise.all([
      this.draftRef(env).get(), this.stateRef(env).get(), this.items(env).select(...itemFields, 'updated', 'thumbnail').get(),
      this.versions(env).orderBy('revision', 'desc').limit(50).select('revision', 'status', 'kind', 'note', 'actor', 'at', 'from', 'error').get(),
      this.db.collection('audit').orderBy('at', 'desc').limit(100).get(),
    ]);
    const live = state.data()?.live ?? 0;
    const liveVersion = live ? (await this.versionRef(env, live).get()).data() : null;
    const config = draft.data()?.config ?? defaults();
    const templates = items.docs.map((doc) => ({ id: doc.id, ...doc.data() })).sort(byOrder);
    return {
      env, live, draftVersion: draft.data()?.version ?? 0, config, liveConfig: liveVersion?.config ?? defaults(),
      problems: problems(config), changes: this.pending(config, templates, liveVersion),
      templates, bundled, features, topics,
      versions: versions.docs.map((doc) => doc.data()), audit: audit.docs.map((doc) => doc.data()),
    };
  }

  /** What publishing the draft would change. */
  pending(config, templates, liveVersion) {
    const live = Object.fromEntries((liveVersion?.items ?? []).map((item) => [item.id, plain(item)]));
    const next = Object.fromEntries(templates.filter((item) => item.status !== 'draft').map((item) => [item.id, plain(item)]));
    const list = changes(liveVersion?.config ?? defaults(), config);
    for (const id of new Set([...Object.keys(live), ...Object.keys(next)])) {
      const [before, after] = [live[id], next[id]];
      if (JSON.stringify(before) !== JSON.stringify(after)) list.push({ path: `template:${id}`, before: before?.status ?? null, after: after?.status ?? null, content: before?.sha256 !== after?.sha256 });
    }
    return list;
  }

  async template(env, id) {
    const doc = await this.items(this.environment(env)).doc(this.itemID(id)).get();
    if (!doc.exists) throw new Refusal('not-found', 'no such template');
    return { id: doc.id, json: (await this.content(doc.data().sha256).get()).data().json };
  }

  /** Template files, by digest: private and never changed. Publishing copies the needed ones to `templateBlobs`. */
  content(sha) { return this.db.doc(`contents/${sha}`); }

  async store(contents) {
    for (let start = 0; start < contents.length; start += 20) {
      const batch = this.db.batch();
      contents.slice(start, start + 20).forEach(({ sha256, json }) => batch.set(this.content(sha256), { json }));
      await batch.commit();
    }
  }

  itemID(id) {
    if (!isTemplateID(id) || !id.startsWith('remote.')) throw new Refusal('invalid-argument', 'not a dashboard template');
    return id;
  }

  // Drafts

  /** Runs `change` while the draft is still the one the editor saw; every edit, template edits included, raises its version. */
  async edit(env, expected, actor, action, detail, change) {
    this.environment(env);
    return this.db.runTransaction(async (tx) => {
      const draft = await tx.get(this.draftRef(env));
      const version = draft.data()?.version ?? 0;
      if (expected !== version) throw new Refusal('aborted', 'the draft changed meanwhile, reload it');
      const config = await change(tx, draft.data()?.config ?? defaults());
      tx.set(this.draftRef(env), { config, version: version + 1, at: this.now(), actor: actor.email ?? '' });
      this.log(tx, actor, action, env, typeof detail === 'function' ? detail() : detail);
      return { draftVersion: version + 1 };
    });
  }

  async saveDraft(env, expected, config, actor) {
    const found = problems(config);
    if (found.length) throw new Refusal('invalid-argument', 'the configuration has errors', found);
    let detail;
    return this.edit(env, expected, actor, 'draft.save', () => detail, async (_, before) => {
      detail = changes(before, config);
      return config;
    });
  }

  async copyDraft(env, expected, from, actor) {
    this.environment(from);
    if (from === env) throw new Refusal('invalid-argument', 'choose another environment');
    return this.edit(env, expected, actor, 'draft.copy', { from }, async (tx) => {
      const source = await tx.get(this.draftRef(from));
      const theirs = await tx.get(this.items(from));
      const mine = await tx.get(this.items(env).select('status'));
      const copied = new Set(theirs.docs.map((doc) => doc.id));
      theirs.docs.forEach((doc) => tx.set(this.items(env).doc(doc.id), doc.data()));
      // Nothing is deleted: what the other environment doesn't have goes back to being a draft.
      mine.docs.filter((doc) => !copied.has(doc.id)).forEach((doc) => tx.update(doc.ref, { status: 'draft' }));
      return source.data()?.config ?? defaults();
    });
  }

  // Templates

  async upload(env, expected, files, actor) {
    if (!Array.isArray(files) || !files.length || files.length > limits.files) throw new Refusal('invalid-argument', 'no files');
    const ready = new Map();
    const refused = [];
    const take = (file, text, picture) => {
      try {
        const made = readTemplate(text, file);
        if (ready.has(made.id)) throw new TemplateError(`same id as another file (${made.id})`);
        ready.set(made.id, { ...made, thumbnail: picture ? thumbnailURL(picture) : null });
      } catch (error) {
        if (!(error instanceof TemplateError)) throw error;
        refused.push({ file, reason: error.message });
      }
    };
    for (const { name, data } of files) {
      if (typeof name !== 'string' || typeof data !== 'string') throw new Refusal('invalid-argument', 'a file is unreadable');
      const bytes = Buffer.from(data, 'base64');
      if (/\.zip$/i.test(name)) {
        try {
          const { documents, skipped } = readZip(bytes);
          refused.push(...skipped);
          if (!documents.length) refused.push({ file: name, reason: 'no JSON files inside' });
          documents.forEach((item) => take(item.file, item.text, item.picture));
        } catch (error) {
          if (!(error instanceof TemplateError)) throw error;
          refused.push({ file: name, reason: error.message });
        }
      } else take(name, bytes.toString('utf8'));
    }
    const [added, updated] = [[], []];
    if (!ready.size) return { added, updated, refused, draftVersion: expected };
    await this.store([...ready.values()]);
    const result = await this.edit(env, expected, actor, 'template.upload', () => ({ added, updated, refused: refused.length }), async (tx, config) => {
      added.length = updated.length = 0;
      const known = await tx.get(this.items(env).select('order'));
      const ids = new Set(known.docs.map((doc) => doc.id));
      let order = Math.max(0, ...known.docs.map((doc) => doc.data().order ?? 0));
      if (new Set([...ids, ...ready.keys()]).size > limits.templates) throw new Refusal('failed-precondition', `more than ${limits.templates} templates`);
      for (const [id, { id: _, json: __, thumbnail, ...content }] of ready) {
        const updatedAt = { updated: this.now() };
        if (ids.has(id)) {
          updated.push(id);
          tx.update(this.items(env).doc(id), { ...content, ...updatedAt, ...(thumbnail ? { thumbnail } : {}) });
        } else {
          added.push(id);
          tx.create(this.items(env).doc(id), { ...content, ...updatedAt, thumbnail, status: 'draft', access: 'free', topics: [], order: ++order });
        }
      }
      return config;
    });
    return { ...result, added, updated, refused };
  }

  /** Status, access, topics, order, picture or content of one template. */
  async updateTemplate(env, expected, id, patch, actor) {
    this.itemID(id);
    const next = {};
    const bad = (what) => { throw new Refusal('invalid-argument', what); };
    for (const [key, value] of Object.entries(patch ?? {})) {
      if (key === 'status') next.status = statuses.includes(value) ? value : bad('unknown status');
      else if (key === 'access') next.access = ['free', 'pro'].includes(value) ? value : bad('unknown access');
      else if (key === 'topics') next.topics = Array.isArray(value) && value.every((item) => topics.includes(item)) ? [...new Set(value)] : bad('unknown topic');
      else if (key === 'order') next.order = Number.isInteger(value) && Math.abs(value) < 1e6 ? value : bad('order must be a number');
      else if (key === 'thumbnail') next.thumbnail = value === null ? null : this.checked(() => thumbnailURL(Buffer.from(String(value), 'base64')));
      else if (key === 'json') {
        const { id: _, json, ...content } = this.checked(() => readTemplate(value, id + '.json'));
        await this.store([{ sha256: content.sha256, json }]);
        Object.assign(next, content);
      } else bad(`unknown field ${key}`);
    }
    if (!Object.keys(next).length) bad('nothing to change');
    const shown = Object.fromEntries(Object.entries(next).filter(([key]) => key !== 'thumbnail'));
    return this.edit(env, expected, actor, 'template.update', { id, ...shown }, async (tx, config) => {
      const ref = this.items(env).doc(id);
      if (!(await tx.get(ref)).exists) throw new Refusal('not-found', 'no such template');
      tx.update(ref, { ...next, updated: this.now() });
      return config;
    });
  }

  checked(work) {
    try { return work(); } catch (error) { throw error instanceof TemplateError ? new Refusal('invalid-argument', error.message) : error; }
  }

  // Releases

  /** The revision Remote Config really has. A release cut off after it became visible is recorded as live here. */
  async settle(env) {
    const revision = await this.remote.revision(env);
    if (revision) {
      await this.db.runTransaction(async (tx) => {
        const state = (await tx.get(this.stateRef(env))).data() ?? {};
        if ((state.live ?? 0) >= revision || state.lockedUntil > this.now()) return;
        const version = await tx.get(this.versionRef(env, revision));
        if (!version.exists) return;
        tx.update(version.ref, { status: 'live', error: FieldValue.delete() });
        tx.set(this.stateRef(env), { live: revision, lockedUntil: FieldValue.delete(), ...(version.data().library ? { library: version.data().library } : {}) }, { merge: true });
      });
    }
    return revision;
  }

  /** Copies the files the app may now read to the public collection. */
  async share(shas) {
    for (let start = 0; start < shas.length; start += 20) {
      const part = shas.slice(start, start + 20);
      const sources = await this.db.getAll(...part.map((sha) => this.content(sha)));
      const batch = this.db.batch();
      sources.forEach((doc) => batch.set(this.db.doc(`templateBlobs/${doc.id}`), { json: doc.data().json }));
      await batch.commit();
    }
  }

  async publish(env, expected, confirm, note, actor) {
    this.environment(env);
    if (confirm !== 'PUBLISH') throw new Refusal('failed-precondition', 'publishing was not confirmed');
    return this.release(env, actor, { kind: 'publish', note }, async (tx) => {
      const draft = await tx.get(this.draftRef(env));
      if ((draft.data()?.version ?? 0) !== expected) throw new Refusal('aborted', 'the draft changed meanwhile, reload it');
      const items = await tx.get(this.items(env));
      return {
        config: draft.data()?.config ?? defaults(),
        items: items.docs.map((doc) => ({ id: doc.id, ...doc.data() })).filter((item) => item.status !== 'draft').sort(byOrder),
      };
    });
  }

  /** An earlier version again, as a new revision; the draft and the templates follow it. */
  async rollback(env, revision, live, confirm, actor) {
    this.environment(env);
    if (confirm !== 'ROLLBACK') throw new Refusal('failed-precondition', 'the rollback was not confirmed');
    if (!Number.isInteger(revision) || revision < 1) throw new Refusal('invalid-argument', 'unknown version');
    return this.release(env, actor, { kind: 'rollback', from: revision, expectedLive: live }, async (tx) => {
      const version = (await tx.get(this.versionRef(env, revision))).data();
      if (!version || version.status !== 'live') throw new Refusal('not-found', 'that version was never live');
      const now = await tx.get(this.items(env).select('status'));
      const kept = new Set(version.items.map((item) => item.id));
      const existing = new Set(now.docs.map((doc) => doc.id));
      const mirror = (writer) => {
        version.items.forEach(({ id, ...item }) => {
          const data = { ...item, updated: this.now() };
          if (existing.has(id)) writer.update(this.items(env).doc(id), data); else writer.set(this.items(env).doc(id), { ...data, thumbnail: null });
        });
        now.docs.filter((doc) => !kept.has(doc.id)).forEach((doc) => writer.update(doc.ref, { status: 'draft' }));
        return version.config;
      };
      return { config: version.config, items: version.items, mirror };
    });
  }

  /** Switches one feature or template on or off in what is live now, without publishing the rest of the draft. */
  async emergency(env, { target, id, off, message }, confirm, actor) {
    this.environment(env);
    if (confirm !== 'NOW') throw new Refusal('failed-precondition', 'the switch was not confirmed');
    if (typeof off !== 'boolean') throw new Refusal('invalid-argument', 'on or off?');
    if (target === 'ads' ? !off : target === 'feature' ? !features.includes(id) : target !== 'template' || !isTemplateID(id)) throw new Refusal('invalid-argument', 'unknown feature or template');
    const apply = (config) => {
      const next = structuredClone(config);
      // Ads can only be stopped here; starting them is a normal publish.
      if (target === 'ads') next.ads.enabled = false;
      else if (target === 'feature') {
        // Off means off for every version; on returns to the percentage that was set.
        next.features[id] = { enabled: !off, rollout: next.features[id].rollout };
        if (off && message && (message.en || message.ar)) next.features[id].message = { en: message.en ?? '', ar: message.ar ?? '' };
      } else {
        next.templates.disabled = next.templates.disabled.filter((item) => item !== id);
        if (off) next.templates.disabled.push(id);
      }
      return next;
    };
    return this.release(env, actor, { kind: 'emergency', note: `${off ? 'off' : 'on'}: ${target === 'ads' ? 'ads' : id}` }, async (tx, live) => {
      const version = live ? (await tx.get(this.versionRef(env, live))).data() : null;
      // The draft gets the same switch, or the next publish would undo it.
      const mirror = (_, draft) => apply(draft);
      return { config: apply(version?.config ?? defaults()), items: version?.items ?? [], mirror };
    });
  }

  /**
   * 1. Reserves the next revision and records the version as "publishing". 2. Writes the public template documents.
   * 3. Remote Config: the moment it becomes visible. 4. Marks it live. A failure before 3 leaves the live one untouched.
   */
  async release(env, actor, { kind, note = '', from = null, expectedLive }, build) {
    const remoteRevision = await this.settle(env);
    const reserved = await this.db.runTransaction(async (tx) => {
      const state = (await tx.get(this.stateRef(env))).data() ?? {};
      if (state.lockedUntil > this.now()) throw new Refusal('aborted', 'another release is running, try again in a minute');
      if (expectedLive !== undefined && expectedLive !== (state.live ?? 0)) throw new Refusal('aborted', 'another version went live meanwhile, reload');
      const { config, items, mirror } = await build(tx, state.live ?? 0);
      const found = problems(config);
      if (found.length) throw new Refusal('failed-precondition', 'the configuration has errors', found);
      const list = items.map((item) => ({ id: item.id, sha256: item.sha256, status: item.status, access: item.access, topics: item.topics ?? [] }));
      const revision = Math.max(state.last ?? 0, state.live ?? 0, remoteRevision) + 1;
      const same = state.library && state.library.list === digest(JSON.stringify(list));
      const index = JSON.stringify({ schemaVersion: 1, revision, templates: list });
      const library = same ? state.library : list.length || state.library ? { revision, sha256: digest(index), list: digest(JSON.stringify(list)) } : null;
      const version = { revision, kind, note: String(note ?? '').slice(0, 500), from, at: this.now(), actor: actor.email ?? '', config, items: items.map((item) => ({ id: item.id, ...plain(item) })), library };
      tx.create(this.versionRef(env, revision), { ...version, status: 'publishing' });
      tx.set(this.stateRef(env), { last: revision, lockedUntil: this.now() + lockMillis }, { merge: true });
      return { revision, config, items, mirror, index: same || !library ? null : index, library, previous: state.live ?? 0 };
    });
    const { revision, config, items, mirror, index, library, previous } = reserved;
    try {
      if (index) await this.share([...new Set(items.map((item) => item.sha256))]);
      if (index) await this.db.doc(`libraryIndexes/${env}-${revision}`).create({ json: index });
      const document = published(config, env, revision, library ? { revision: library.revision, sha256: library.sha256 } : { revision: 0, sha256: '' });
      await this.remote.publish(env, JSON.stringify(document), `${kind} ${env} ${revision}`);
    } catch (error) {
      const batch = this.db.batch();
      batch.update(this.versionRef(env, revision), { status: 'failed', error: String(error.message).slice(0, 300) });
      batch.set(this.stateRef(env), { lockedUntil: FieldValue.delete() }, { merge: true });
      this.log(batch, actor, `${kind}.failed`, env, { revision, error: String(error.message).slice(0, 300) });
      await batch.commit();
      throw new Refusal('unavailable', `not published, version ${previous} is still live: ${error.message}`);
    }
    await this.db.runTransaction(async (tx) => {
      const draft = await tx.get(this.draftRef(env));
      tx.update(this.versionRef(env, revision), { status: 'live' });
      tx.set(this.stateRef(env), { live: revision, lockedUntil: FieldValue.delete(), ...(library ? { library } : {}) }, { merge: true });
      if (mirror) {
        const config = mirror(tx, draft.data()?.config ?? defaults());
        tx.set(this.draftRef(env), { config, version: (draft.data()?.version ?? 0) + 1, at: this.now(), actor: actor.email ?? '' });
      }
      this.log(tx, actor, kind, env, { revision, previous, from, note, warnings: warnings(config, new Set([...bundled, ...items].map((item) => item.id))) });
    });
    return { revision, previous };
  }
}
