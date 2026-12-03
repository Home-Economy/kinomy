// Clerk webhook: keeps public.users in step with Clerk. (Users are also
// created lazily on their first API call, so ordering doesn't matter.)
// Mounted before express.json(): the signature is over the raw body.
import express, { Router } from 'express';
import { verifyWebhook } from '@clerk/express/webhooks';
import { asService } from '../db.js';

export const webhooksRouter = Router();

webhooksRouter.post('/webhooks/clerk', express.raw({ type: 'application/json', limit: '256kb' }), async (req, res) => {
  let evt;
  try {
    evt = await verifyWebhook(req); // CLERK_WEBHOOK_SIGNING_SECRET
  } catch {
    return res.status(400).json({ ok: false, error: 'invalid_signature' });
  }

  try {
    const user = evt.data;
    if ((evt.type === 'user.created' || evt.type === 'user.updated') && user.private_metadata?.kinomy_managed_kid) {
      // Logins the server made for kids: the parent-given name lives in the
      // database already; the Clerk username is random and never shown.
    } else if (evt.type === 'user.created' || evt.type === 'user.updated') {
      const name = [user.first_name, user.last_name].filter(Boolean).join(' ') || user.username || null;
      await asService((c) => c.query('SELECT service.upsert_user($1, $2)', [user.id, name]));
    } else if (evt.type === 'user.deleted' && user.id) {
      await asService((c) => c.query('SELECT service.delete_user($1)', [user.id]));
    }
    res.json({ ok: true });
  } catch (err) {
    console.error('clerk webhook failed', evt.type, err.message);
    res.status(500).json({ ok: false }); // Clerk retries
  }
});
