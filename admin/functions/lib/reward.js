// Google's signed word that a rewarded ad was watched (ADR-054). The app reads `rewardClaims/{claim}` by the random
// name it made for that ad; nothing about the user is received from the app or stored.
import { verify } from 'node:crypto';

export const keysURL = 'https://www.gstatic.com/admob/reward/verifier-keys.json';
/** The rewarded ad unit whose rewards count. Google's callback carries only its last part. */
export const rewardedUnit = '9963937036';
const keyLifetime = 12 * 3600_000;
const claimLifetime = 14 * 86400_000;
/** An old callback can't be replayed later. */
const oldest = 24 * 3600_000;

export class RewardError extends Error {
  constructor(status, message) { super(message); this.status = status; }
}

/** The callback's values when its signature is Google's. `query` is the raw query string: its order is part of what was signed. */
export function verified(query, keys) {
  const at = query.indexOf('&signature=');
  if (at < 1 || query.length > 4000) throw new RewardError(400, 'no signature');
  const last = new URLSearchParams(query.slice(at + 1));
  const names = [...last.keys()];
  if (names.length !== 2 || names[1] !== 'key_id') throw new RewardError(400, 'signature and key_id must come last');
  const key = keys.get(last.get('key_id'));
  if (!key) throw new RewardError(403, 'unknown key');
  let content;
  try { content = decodeURIComponent(query.slice(0, at)); } catch { throw new RewardError(400, 'unreadable'); }
  let good = false;
  try { good = verify('sha256', Buffer.from(content), { key: Buffer.from(key, 'base64'), format: 'der', type: 'spki' }, Buffer.from(last.get('signature'), 'base64url')); } catch { /* A malformed signature is a wrong one. */ }
  if (!good) throw new RewardError(403, 'wrong signature');
  return new URLSearchParams(query.slice(0, at));
}

export class RewardService {
  constructor({ db, fetchKeys = () => fetch(keysURL, { signal: AbortSignal.timeout(8000) }).then((answer) => answer.json()), now = () => Date.now() }) {
    Object.assign(this, { db, fetchKeys, now, keys: new Map(), read: 0 });
  }

  /** Google changes its keys: they are kept half a day, and asked for again at most once a minute for an unknown one. */
  async currentKeys(id) {
    const age = this.now() - this.read;
    if (age > keyLifetime || (!this.keys.has(id) && age > 60_000)) {
      const { keys } = await this.fetchKeys();
      this.keys = new Map(keys.map((item) => [String(item.keyId), item.base64]));
      this.read = this.now();
    }
    return this.keys;
  }

  /** Stores a reward once. Returns what happened, for the log. */
  async receive(query) {
    const values = verified(query, await this.currentKeys(new URLSearchParams(query).get('key_id')));
    const claim = values.get('custom_data') ?? '';
    const transaction = values.get('transaction_id') ?? '';
    // AdMob's "Verify URL" button and other ad units are signed too: a friendly answer, nothing stored.
    if (values.get('ad_unit') !== rewardedUnit || !/^[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}$/.test(claim)) return 'ignored';
    if (!/^[0-9A-Za-z]{8,128}$/.test(transaction)) throw new RewardError(400, 'no transaction');
    // Google sends milliseconds.
    const age = this.now() - Number(values.get('timestamp'));
    if (!(age > -600_000 && age < oldest)) throw new RewardError(400, 'too old');
    const expireAt = new Date(this.now() + claimLifetime);
    return this.db.runTransaction(async (tx) => {
      const [used, kept] = [this.db.doc(`rewardTransactions/${transaction}`), this.db.doc(`rewardClaims/${claim}`)];
      const [seen, known] = await tx.getAll(used, kept);
      if (seen.exists || known.exists) return 'duplicate';
      tx.create(used, { claim, expireAt });
      tx.create(kept, { json: JSON.stringify({ claim, at: this.now() }), expireAt });
      return 'stored';
    });
  }
}
