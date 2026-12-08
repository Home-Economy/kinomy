// Serves the web build (web/dist, built by Vite) from the same origin as the
// API, with a content security policy that lets Clerk's browser SDK load:
// the landing page at /, the app at /app.
import { existsSync } from 'node:fs';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import express, { Router } from 'express';
import helmet from 'helmet';
import { compressBuffer, pickEncoding } from './compress.js';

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

const STATIC_TYPES = {
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.html': 'text/html; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.json': 'application/json; charset=utf-8',
  '.xml': 'application/xml; charset=utf-8',
  '.txt': 'text/plain; charset=utf-8',
};

const COMPRESSED_CACHE_MAX = 96;

export function webRouter() {
  const router = Router();
  if (!existsSync(path.join(DIST, 'index.html'))) return router;

  // Serve compressed (br/gzip) Vite hashed assets and HTML pages directly from
  // Express with an in-memory cache so assets are compressed once per server lifetime.
  const compressedCache = new Map();
  async function getCompressed(absPath, encoding) {
    const key = `${encoding}:${absPath}`;
    const hit = compressedCache.get(key);
    if (hit) return hit;
    const raw = await readFile(absPath);
    const out = raw.length >= 1024 ? await compressBuffer(raw, encoding, { staticAsset: true }) : null;
    const entry = out && out.length < raw.length ? { buf: out, encoding } : { buf: raw, encoding: null };
    if (absPath.includes(`${path.sep}assets${path.sep}`)) {
      compressedCache.set(key, entry);
      if (compressedCache.size > COMPRESSED_CACHE_MAX) {
        compressedCache.delete(compressedCache.keys().next().value);
      }
    }
    return entry;
  }

  router.use((req, res, next) => {
    if (req.method !== 'GET') return next();
    const encoding = pickEncoding(req.headers['accept-encoding']);
    if (!encoding) return next();
    const ext = path.extname(req.path).toLowerCase();
    const contentType = STATIC_TYPES[ext];
    if (!contentType) return next();
    const rel = req.path.replace(/^\/+/, '');
    if (!rel) return next();
    const absPath = path.resolve(DIST, rel);
    if (!absPath.startsWith(`${DIST}${path.sep}`) || !existsSync(absPath)) return next();

    getCompressed(absPath, encoding).then((entry) => {
      if (res.headersSent) return;
      res.set('Content-Type', contentType);
      res.vary('Accept-Encoding');
      if (absPath.includes(`${path.sep}assets${path.sep}`)) {
        res.set('Cache-Control', 'public, max-age=31536000, immutable');
      } else if (/[\\/](fonts|bo|stickers|og|screens)[\\/]/.test(absPath)) {
        res.set('Cache-Control', 'public, max-age=604800, stale-while-revalidate=86400');
      } else if (ext === '.html') {
        res.set('Cache-Control', 'no-cache');
      }
      if (entry.encoding) res.set('Content-Encoding', entry.encoding);
      res.set('Content-Length', String(entry.buf.length));
      res.send(entry.buf);
    }).catch(() => next());
  });

  router.use(express.static(DIST, {
    index: false,
    redirect: false,
    setHeaders: (res, file) => {
      // Vite fingerprints assets; the HTML pages must always be fresh.
      if (file.includes(`${path.sep}assets${path.sep}`)) res.set('Cache-Control', 'public, max-age=31536000, immutable');
      // Fonts, screenshots, Bo art and store stickers keep their names across releases: cache a week, then revalidate.
      else if (/[\\/](fonts|bo|stickers|og|screens)[\\/]/.test(file)) res.set('Cache-Control', 'public, max-age=604800, stale-while-revalidate=86400');
    },
  }));

  const fapi = clerkFrontendHost();
  const sendHtml = (file, extraHeaders = null) => (req, res, next) => {
    const absPath = path.join(DIST, file);
    res.set('Cache-Control', 'no-cache');
    if (extraHeaders) res.set(extraHeaders);
    const encoding = pickEncoding(req.headers['accept-encoding']);
    if (!encoding) return res.sendFile(absPath);
    getCompressed(absPath, encoding).then((entry) => {
      if (res.headersSent) return;
      res.set('Content-Type', 'text/html; charset=utf-8');
      res.vary('Accept-Encoding');
      if (entry.encoding) res.set('Content-Encoding', entry.encoding);
      res.set('Content-Length', String(entry.buf.length));
      res.send(entry.buf);
    }).catch(() => next());
  };

  router.get('/', sendHtml('index.html'));
  // The signed-in app is never for search engines; preconnect to Clerk's FAPI early.
  const appHeaders = {
    'X-Robots-Tag': 'noindex, nofollow',
    ...(fapi ? { Link: `<https://${fapi}>; rel=preconnect; crossorigin` } : {}),
  };
  router.get(['/app', '/app/*'], (req, res, next) => (req.accepts('html')
    ? sendHtml('app/index.html', appHeaders)(req, res, next)
    : next()));
  router.get('*', (req, res, next) => {
    if (NOT_WEB.test(req.path) || !req.accepts('html')) return next();
    if (LEGACY_APP.test(req.path)) return res.redirect(301, `/app${req.originalUrl}`);
    res.redirect(302, '/');
  });
  return router;
}
