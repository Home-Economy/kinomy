// Who is calling. Clerk verifies the session token (Authorization: Bearer from
// the native apps). Roles are not in Clerk: they live per family in Postgres.
import { clerkMiddleware, getAuth, verifyToken } from '@clerk/express';
import { HttpError } from './errors.js';

// Local development without Clerk keys: KINOMY_DEV_AUTH=1 trusts an
// X-Dev-User header, or a bearer token holding the user id (the web app's dev
// sign-in sends that). Refused in production.
export const devAuth = process.env.KINOMY_DEV_AUTH === '1';
if (devAuth && process.env.NODE_ENV === 'production') {
  throw new Error('KINOMY_DEV_AUTH must not be set in production');
}

export function authMiddleware() {
  if (devAuth) {
    console.warn('KINOMY_DEV_AUTH is on: trusting X-Dev-User headers (development only)');
    return (req, _res, next) => {
      const bearer = /^Bearer (.+)$/.exec(req.get('authorization') || '')?.[1];
      req.userId = req.get('x-dev-user') || bearer || null;
      next();
    };
  }
  const clerk = clerkMiddleware();
  return (req, res, next) =>
    clerk(req, res, (err) => {
      if (err) return next(err);
      req.userId = getAuth(req).userId || null;
      next();
    });
}

export function requireUser(req, _res, next) {
  if (!req.userId) return next(new HttpError(401, 'not_authenticated'));
  next();
}

// For the realtime socket: verify a bearer token outside Express.
export async function userIdFromToken(token) {
  if (!token) return null;
  if (devAuth) return token;
  try {
    const payload = await verifyToken(token, { secretKey: process.env.CLERK_SECRET_KEY });
    return payload.sub || null;
  } catch {
    return null;
  }
}
