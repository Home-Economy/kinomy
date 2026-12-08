// Serves the web build (web/dist, built by Vite) from the same origin as the
// API, with a content security policy that lets Clerk's browser SDK load:
// the landing page at /, the app at /app.
import { existsSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import express, { Router } from 'express';
import helmet from 'helmet';

const DIST = process.env.KINOMY_WEB_DIST
  || path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../web/dist');

// The publishable key encodes the Frontend API host ("pk_live_<base64 host$>").
export function clerkFrontendHost(key = process.env.CLERK_PUBLISHABLE_KEY || '') {
  const encoded = key.split('_')[2];
  if (!encoded) return null;
  const host = Buffer.from(encoded, 'base64').toString('utf8').replace(/\$$/, '');
  return /^[a-z0-9.-]+$/i.test(host) ? host : null;
}

export function securityHeaders() {
  const fapi = clerkFrontendHost();
  // *.protect.clerk.com: Clerk's bot protection. It loads a script from the
  // cdn host, then probes per-instance hosts, some on non-standard ports.
  const clerk = fapi ? [`https://${fapi}`] : [];
  const protect = fapi ? ['https://cdn.protect.clerk.com'] : [];
  const protectProbes = fapi ? ['https://*.protect.clerk.com', 'https://*.protect.clerk.com:*'] : [];
  return helmet({
    contentSecurityPolicy: {
      directives: {
        defaultSrc: ["'self'"],
        scriptSrc: ["'self'", ...clerk, ...protect, 'https://challenges.cloudflare.com'],
        connectSrc: ["'self'", ...clerk, ...protect, ...protectProbes, 'wss:', 'ws:'],
        imgSrc: ["'self'", 'data:', 'blob:', 'https://img.clerk.com'],
        styleSrc: ["'self'", "'unsafe-inline'"],
        fontSrc: ["'self'", 'data:'],
        workerSrc: ["'self'", 'blob:'],
        frameSrc: ['https://challenges.cloudflare.com'],
        formAction: ["'self'"],
        objectSrc: ["'none'"],
        frameAncestors: ["'none'"],
      },
    },
  });
}

const NOT_WEB = /^\/(api|auth|webhooks|realtime|health)(\/|$)/;
// Paths the app used before it moved under /app (invite and sign-in links in
// the wild, Clerk emails, bookmarks): sent on to the same place under /app.
const LEGACY_APP = /^\/(join|kid-login|sign-in|sign-up|invest|store|register|chores|kids|settings|notifications)(\/|$)/;

export function webRouter() {
  const router = Router();
  if (!existsSync(path.join(DIST, 'index.html'))) return router;
  router.use(express.static(DIST, {
    index: false,
    redirect: false,
    setHeaders: (res, file) => {
      // Vite fingerprints assets; the HTML pages must always be fresh.
      if (file.includes(`${path.sep}assets${path.sep}`)) res.set('Cache-Control', 'public, max-age=31536000, immutable');
      // Fonts, Bo art and store stickers keep their names across releases: cache a week, then revalidate.
      else if (/[\\/](fonts|bo|stickers|og)[\\/]/.test(file)) res.set('Cache-Control', 'public, max-age=604800, stale-while-revalidate=86400');
    },
  }));
  const page = (file) => (_req, res) => res.set('Cache-Control', 'no-cache').sendFile(path.join(DIST, file));
  router.get('/', page('index.html'));
  // The signed-in app is never for search engines.
  router.get(['/app', '/app/*'], (req, res, next) => (req.accepts('html')
    ? page('app/index.html')(req, res.set('X-Robots-Tag', 'noindex, nofollow'))
    : next()));
  router.get('*', (req, res, next) => {
    if (NOT_WEB.test(req.path) || !req.accepts('html')) return next();
    if (LEGACY_APP.test(req.path)) return res.redirect(301, `/app${req.originalUrl}`);
    res.redirect(302, '/');
  });
  return router;
}
