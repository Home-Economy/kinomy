// Kid sign-in by QR. Not behind Clerk auth: the kid isn't signed in yet.
// The scanned one-time code (10 minutes, single use, stored hashed) is traded
// for a short-lived Clerk sign-in token, which the app redeems with
// signInWithTicket. Strictly rate limited per IP.
import express, { Router } from 'express';
import { rateLimit } from 'express-rate-limit';
import { clerkClient } from '@clerk/express';
import { asService } from '../db.js';
import { HttpError } from '../errors.js';

export const kidLoginRouter = Router();

kidLoginRouter.post(
  '/auth/kid-login',
  rateLimit({
    windowMs: 15 * 60_000,
    limit: 20,
    standardHeaders: 'draft-8',
    legacyHeaders: false,
    message: { ok: false, error: 'rate_limited' },
  }),
  express.json({ limit: '2kb' }),
  async (req, res, next) => {
    try {
      const code = req.body?.code;
      if (typeof code !== 'string' || code.length < 16 || code.length > 64) {
        throw new HttpError(404, 'login_code_invalid');
      }
      const { rows } = await asService((c) => c.query('SELECT service.redeem_kid_login_code($1) AS result', [code]));
      const { user_id: userId } = rows[0].result;

      let token;
      try {
        token = await clerkClient.signInTokens.createSignInToken({ userId, expiresInSeconds: 120 });
      } catch (err) {
        console.error('sign-in token failed', err.message);
        throw new HttpError(502, 'login_failed');
      }
      res.json({ ok: true, ticket: token.token });
    } catch (err) {
      next(err);
    }
  },
);
