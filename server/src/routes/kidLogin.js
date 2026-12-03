// Kid sign-in and setup by QR. Not behind Clerk auth: the kid has no session.
//
//   POST /auth/invite-preview {token}                      -> which family, kid or parent invite
//   POST /auth/kid-signup     {token, display_name, handle} -> new kid login, joined, signed in
//   POST /auth/kid-login      {code}                        -> existing kid signed back in
//
// Signing in = a short-lived Clerk sign-in token the app redeems with
// signInWithTicket. Invites and codes are single use, short-lived and stored
// hashed; these routes are strictly rate limited per IP.
import { randomBytes } from 'node:crypto';
import express, { Router } from 'express';
import { rateLimit } from 'express-rate-limit';
import { clerkClient } from '@clerk/express';
import { asService } from '../db.js';
import { HttpError } from '../errors.js';

export const kidLoginRouter = Router();

kidLoginRouter.use('/auth', rateLimit({
  windowMs: 15 * 60_000,
  limit: 30,
  standardHeaders: 'draft-8',
  legacyHeaders: false,
  message: { ok: false, error: 'rate_limited' },
}), express.json({ limit: '2kb' }));

const service = async (sql, params) => (await asService((c) => c.query(sql, params))).rows[0].result;

function token(value, error) {
  if (typeof value !== 'string' || value.length < 16 || value.length > 64) throw new HttpError(404, error);
  return value;
}

async function signInTicket(userId) {
  try {
    const t = await clerkClient.signInTokens.createSignInToken({ userId, expiresInSeconds: 120 });
    return t.token;
  } catch (err) {
    console.error('sign-in token failed', err.message);
    throw new HttpError(502, 'login_failed');
  }
}

const route = (fn) => async (req, res, next) => {
  try {
    res.json(await fn(req.body || {}));
  } catch (err) {
    next(err);
  }
};

kidLoginRouter.post('/auth/invite-preview', route(async (body) =>
  service('SELECT service.preview_invite($1) AS result', [token(body.token, 'invite_invalid')])));

kidLoginRouter.post('/auth/kid-signup', route(async (body) => {
  const invite = token(body.token, 'invite_invalid');
  const { display_name: displayName, handle } = body;
  if (typeof displayName !== 'string' || typeof handle !== 'string') throw new HttpError(400, 'invalid_input');

  // Invite, name and handle checked first, so we rarely make a login we then delete.
  const check = await service('SELECT service.check_kid_signup($1, $2, $3) AS result', [invite, displayName, handle]);

  let userId;
  try {
    const user = await clerkClient.users.createUser({
      username: `kid_${randomBytes(9).toString('hex')}`, // never shown; kids sign in by QR
      skipPasswordRequirement: true,
      skipLegalChecks: true, // the parent's invite stands in for consent
      privateMetadata: { kinomy_managed_kid: true },
    });
    userId = user.id;
  } catch (err) {
    console.error('kid login create failed', err?.errors?.[0]?.longMessage || err.message);
    throw new HttpError(502, 'login_create_failed');
  }

  let joined;
  try {
    joined = await service('SELECT service.redeem_invite_as_new_kid($1, $2, $3, $4) AS result',
      [invite, userId, displayName, check.handle]);
  } catch (err) {
    // A race (handle taken, invite used meanwhile): don't leave an orphan login.
    await clerkClient.users.deleteUser(userId).catch((e) => console.error('orphan kid login not deleted', userId, e.message));
    throw err;
  }
  return { ok: true, family_id: joined.family_id, ticket: await signInTicket(userId) };
}));

kidLoginRouter.post('/auth/kid-login', route(async (body) => {
  const { user_id: userId } = await service('SELECT service.redeem_kid_login_code($1) AS result',
    [token(body.code, 'login_code_invalid')]);
  return { ok: true, ticket: await signInTicket(userId) };
}));
