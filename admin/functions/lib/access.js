// Who may call: decided here, on the server, from the verified token and the account itself (ADR-053).
export class AccessError extends Error {
  constructor(code, message) { super(message); this.code = code; }
}

export const sessionSeconds = 12 * 3600;

/**
 * `auth` is what Firebase verified; `getUser` reads the account now, so removing an administrator or disabling the
 * account works at once and not when the token ends. `isEmulator` only drops the second factor, which the emulator lacks.
 */
export async function requireAdmin(auth, getUser, { isEmulator = false, now = Date.now() } = {}) {
  if (!auth?.uid) throw new AccessError('unauthenticated', 'sign in first');
  const token = auth.token ?? {};
  if (token.admin !== true) throw new AccessError('permission-denied', 'not an administrator');
  if (now / 1000 - token.auth_time > sessionSeconds) throw new AccessError('unauthenticated', 'sign in again');
  const user = await getUser(auth.uid);
  if (user.disabled || user.customClaims?.admin !== true) throw new AccessError('permission-denied', 'not an administrator');
  if (user.tokensValidAfterTime && Date.parse(user.tokensValidAfterTime) / 1000 > token.auth_time) throw new AccessError('unauthenticated', 'sign in again');
  if (!isEmulator && (!token.firebase?.sign_in_second_factor || !user.multiFactor?.enrolledFactors?.length)) {
    throw new AccessError('failed-precondition', 'a second factor is required');
  }
  return { uid: auth.uid, email: user.email ?? '' };
}
