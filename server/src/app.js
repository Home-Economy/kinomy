import express from 'express';
import { rateLimit } from 'express-rate-limit';
import { authMiddleware, requireUser } from './auth.js';
import { compressMiddleware } from './compress.js';
import { errorHandler } from './errors.js';
import { rpcRouter } from './routes/rpc.js';
import { photosRouter } from './routes/photos.js';
import { storePhotosRouter } from './routes/storePhotos.js';
import { adminRouter } from './routes/admin.js';
import { webhooksRouter } from './routes/webhooks.js';
import { kidLoginRouter } from './routes/kidLogin.js';
import { marketRouter } from './routes/market.js';
import { securityHeaders, webRouter } from './web.js';

export function createApp() {
  const app = express();
  app.disable('x-powered-by');
  app.set('trust proxy', Number(process.env.TRUST_PROXY_HOPS || 0));
  app.use(securityHeaders());

  app.get('/health', (_req, res) => res.json({ ok: true }));

  // Before express.json(): needs the raw body for the signature check.
  app.use(webhooksRouter);
  // Kid QR sign-in: before Clerk auth (the kid has no session yet).
  app.use(kidLoginRouter);

  // 96kb: chart drawings may be up to 64 KB of JSON.
  app.use('/api', compressMiddleware());
  app.use('/api', express.json({ limit: '96kb' }));
  app.use('/api', authMiddleware(), requireUser);
  app.use('/api', rateLimit({
    windowMs: 60_000,
    limit: 300,
    standardHeaders: 'draft-8',
    legacyHeaders: false,
    keyGenerator: (req) => req.userId,
    skip: (req) => req.method === 'GET' && req.path.endsWith('/photo'),
    message: { ok: false, error: 'rate_limited' },
  }));
  app.use('/api', rpcRouter, marketRouter, photosRouter, storePhotosRouter, adminRouter);

  // The web app (when built): static files, and index.html for its routes.
  app.use(webRouter());

  app.use((_req, res) => res.status(404).json({ ok: false, error: 'not_found' }));
  app.use(errorHandler);
  return app;
}
