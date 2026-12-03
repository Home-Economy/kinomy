// Parent actions on a kid's login (kids have no email, so a parent does
// these from their phone), and removing a kid. The database decides whether
// the caller may act (api.kid_login_id / api.remove_member); this layer then
// calls Clerk's Backend API and storage.
import { randomBytes } from 'node:crypto';
import { Router } from 'express';
import { clerkClient } from '@clerk/express';
import { asService, callApi } from '../db.js';
import { HttpError, sendResult } from '../errors.js';
import { deleteFile } from '../storage.js';

export const adminRouter = Router();

async function kidLogin(req) {
  const result = await callApi(req.userId, 'kid_login_id', {
    family_id: req.params.familyId,
    kid_id: req.params.kidId,
  });
  return result.user_id;
}

function clerkMessage(err) {
  return err?.errors?.[0]?.longMessage || err?.errors?.[0]?.message || err?.message;
}

// A parent adds a kid from their own phone. The kid gets a Clerk login with
// no email and no password (a random, never-shown username), and signs in by
// scanning the one-time code returned here.
adminRouter.post('/families/:familyId/kids', async (req, res, next) => {
  try {
    const { display_name: displayName, handle } = req.body || {};
    if (typeof displayName !== 'string' || typeof handle !== 'string') {
      throw new HttpError(400, 'invalid_input');
    }
    // Parent + handle checks first, so we rarely make a login we then delete.
    const check = await callApi(req.userId, 'check_new_kid', { family_id: req.params.familyId, handle });

    let kidUserId;
    try {
      const user = await clerkClient.users.createUser({
        username: `kid_${randomBytes(9).toString('hex')}`,
        skipPasswordRequirement: true,
        skipLegalChecks: true, // the parent accepts the terms for their kid
        privateMetadata: { kinomy_managed_kid: true },
      });
      kidUserId = user.id;
    } catch (err) {
      throw new HttpError(502, 'login_create_failed', clerkMessage(err));
    }

    try {
      const { rows } = await asService((c) => c.query(
        'SELECT service.create_kid($1, $2, $3, $4, $5) AS result',
        [req.userId, req.params.familyId, kidUserId, displayName, check.handle],
      ));
      res.json(rows[0].result);
    } catch (err) {
      // Don't leave an orphan login behind (e.g. a handle taken in a race).
      await clerkClient.users.deleteUser(kidUserId).catch((e) => console.error('orphan kid login not deleted', kidUserId, e.message));
      throw err;
    }
  } catch (err) {
    next(err);
  }
});

// A parent sets a new password for their kid and signs them out everywhere.
adminRouter.post('/families/:familyId/kids/:kidId/password', async (req, res, next) => {
  try {
    const password = req.body?.password;
    if (typeof password !== 'string' || password.length < 8 || password.length > 128) {
      throw new HttpError(400, 'invalid_password', 'Passwords are 8 to 128 characters.');
    }
    const userId = await kidLogin(req);
    try {
      await clerkClient.users.updateUser(userId, { password, signOutOfOtherSessions: true });
    } catch (err) {
      // Clerk rejects weak/breached passwords and accounts without passwords
      // (Sign in with Apple/Google).
      const message = err?.errors?.[0]?.longMessage || err?.errors?.[0]?.message;
      throw new HttpError(422, 'password_rejected', message);
    }
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
});

// Revoke every active session of the kid's login.
adminRouter.post('/families/:familyId/kids/:kidId/sign-out-everywhere', async (req, res, next) => {
  try {
    const userId = await kidLogin(req);
    const { data: sessions } = await clerkClient.sessions.getSessionList({ userId, status: 'active', limit: 100 });
    await Promise.all(sessions.map((s) => clerkClient.sessions.revokeSession(s.id)));
    res.json({ ok: true, revoked: sessions.length });
  } catch (err) {
    next(err);
  }
});

// Remove a kid from the family and delete their data (PIN required).
adminRouter.delete('/families/:familyId/kids/:kidId', async (req, res, next) => {
  try {
    const result = await callApi(req.userId, 'remove_member', {
      family_id: req.params.familyId,
      kid_id: req.params.kidId,
      pin: req.body?.pin,
      idempotency_key: req.body?.idempotency_key,
    });
    if (!result.ok) return sendResult(res, result);

    // Best effort after the database commit; failures are logged, and a
    // retry with the same idempotency key replays and tries again.
    for (const p of result.photo_paths || []) {
      await deleteFile(p).catch((err) => console.error('photo delete failed', p, err.message));
    }
    if (result.delete_login && result.user_id) {
      await clerkClient.users.deleteUser(result.user_id).catch((err) => {
        if (err?.status !== 404) console.error('clerk user delete failed', err.message);
      });
    }
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
});
