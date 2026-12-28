// Remote Config through the Admin SDK: one parameter per environment holds the whole document (ADR-053).
export const parameter = (environment) => 'ws_config_' + environment;

export class RemoteConfigPublisher {
  constructor(remoteConfig) { this.remoteConfig = remoteConfig; }

  async revision(environment) {
    const template = await this.remoteConfig.getTemplate();
    try { return JSON.parse(template.parameters[parameter(environment)].defaultValue.value).revision ?? 0; } catch { return 0; }
  }

  /** The ETag of the template that was read guards the write: a concurrent change is read again, never overwritten. */
  async publish(environment, text, description) {
    for (let attempt = 1; ; attempt += 1) {
      const template = await this.remoteConfig.getTemplate();
      template.parameters[parameter(environment)] = { defaultValue: { value: text }, valueType: 'JSON', description: 'Widget Studio dashboard. Do not edit here.' };
      template.version = { description };
      try {
        await this.remoteConfig.validateTemplate(template);
        await this.remoteConfig.publishTemplate(template);
        return;
      } catch (error) {
        if (attempt >= 3 || !/etag|failed-precondition|version-mismatch|aborted/i.test(`${error.code} ${error.message}`)) throw error;
      }
    }
  }
}

/** The emulator suite has no Remote Config: the text goes to a document instead. */
export class EmulatedPublisher {
  constructor(db) { this.db = db; }
  ref(environment) { return this.db.doc(`emulatedRemoteConfig/${environment}`); }
  async revision(environment) {
    const text = (await this.ref(environment).get()).data()?.text;
    return text ? JSON.parse(text).revision : 0;
  }
  async publish(environment, text) { await this.ref(environment).set({ text }); }
}
