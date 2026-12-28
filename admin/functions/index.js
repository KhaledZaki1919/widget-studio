// The dashboard's only way in (ADR-053): one callable function, administrators with a second factor only.
import { initializeApp } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { getFirestore } from 'firebase-admin/firestore';
import { getRemoteConfig } from 'firebase-admin/remote-config';
import { logger } from 'firebase-functions';
import { HttpsError, onCall, onRequest } from 'firebase-functions/v2/https';
import { AccessError, requireAdmin } from './lib/access.js';
import { EmulatedPublisher, RemoteConfigPublisher } from './lib/remote.js';
import { RewardError, RewardService } from './lib/reward.js';
import { AdminService, Refusal } from './lib/service.js';

initializeApp();
// Set by the emulator suite, never on Google's servers.
const isEmulator = process.env.FUNCTIONS_EMULATOR === 'true';
const project = process.env.GCLOUD_PROJECT;
const db = getFirestore();
const service = new AdminService({ db, remote: isEmulator ? new EmulatedPublisher(db) : new RemoteConfigPublisher(getRemoteConfig()) });

const actions = {
  overview: ['read', (data) => service.overview(data.env)],
  template: ['read', (data) => service.template(data.env, data.id)],
  saveDraft: ['write', (data, actor) => service.saveDraft(data.env, data.draftVersion, data.config, actor)],
  copyDraft: ['write', (data, actor) => service.copyDraft(data.env, data.draftVersion, data.from, actor)],
  upload: ['write', (data, actor) => service.upload(data.env, data.draftVersion, data.files, actor)],
  updateTemplate: ['write', (data, actor) => service.updateTemplate(data.env, data.draftVersion, data.id, data.patch, actor)],
  publish: ['release', (data, actor) => service.publish(data.env, data.draftVersion, data.confirm, data.note, actor)],
  rollback: ['release', (data, actor) => service.rollback(data.env, data.revision, data.live, data.confirm, actor)],
  emergency: ['emergency', (data, actor) => service.emergency(data.env, data, data.confirm, actor)],
};

export const admin = onCall({
  region: 'us-central1', maxInstances: 3, memory: '512MiB', timeoutSeconds: 120,
  cors: isEmulator ? true : [`https://${project}.web.app`, `https://${project}.firebaseapp.com`],
}, async (request) => {
  const name = String(request.data?.action ?? '');
  try {
    const actor = await requireAdmin(request.auth, (uid) => getAuth().getUser(uid), { isEmulator });
    if (!Object.hasOwn(actions, name)) throw new Refusal('invalid-argument', 'unknown action');
    const [kind, run] = actions[name];
    await service.limit(actor.uid, kind);
    return await run(request.data, actor);
  } catch (error) {
    if (error instanceof AccessError) {
      logger.warn('denied', { action: name.slice(0, 40), uid: request.auth?.uid ?? null, reason: error.message });
      throw new HttpsError(error.code, error.message);
    }
    if (error instanceof Refusal) throw new HttpsError(error.code, error.message, error.details);
    logger.error('failed', { action: name.slice(0, 40), error: String(error.stack ?? error) });
    throw new HttpsError('internal', 'something went wrong, see the function log');
  }
});

// Google's callback after a rewarded ad (ADR-054). Open to the internet, so it accepts only what Google signed.
const rewards = new RewardService({ db });
export const adReward = onRequest({ region: 'us-central1', maxInstances: 3, memory: '256MiB', timeoutSeconds: 30, invoker: 'public', cors: false }, async (request, response) => {
  if (request.method !== 'GET') return void response.status(405).end();
  try {
    logger.info('reward', { result: await rewards.receive(request.originalUrl.split('?').slice(1).join('?')) });
    response.status(200).end();
  } catch (error) {
    if (error instanceof RewardError) {
      logger.warn('reward refused', { reason: error.message });
      return void response.status(error.status).end();
    }
    // Google tries again after a server error.
    logger.error('reward failed', { error: String(error.stack ?? error) });
    response.status(500).end();
  }
});
