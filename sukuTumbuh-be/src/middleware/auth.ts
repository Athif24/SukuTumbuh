import { decodeProtectedHeader, importX509, jwtVerify, type JWTPayload } from 'jose';
import type { Context, Next } from 'hono';
import { HTTPException } from 'hono/http-exception';

import type { db } from '../db/index.js';
import type { SavingsBatchRunner } from '../db/runner.js';
import type { PasswordResetMailer } from '../services/password-reset-mailer.js';
import type { PasswordResetLinkGenerator } from '../services/password-reset.js';

export const GOOGLE_CERTS_URL =
  'https://www.googleapis.com/robot/v1/metadata/x509/securetoken@system.gserviceaccount.com';

const CLOCK_TOLERANCE_SECONDS = 60;
const FALLBACK_CACHE_SECONDS = 60;

type GoogleCerts = Record<string, string>;

interface CertsCache {
  certs: GoogleCerts;
  expiresAt: number;
}

let certsCache: CertsCache | null = null;
let certsInflight: Promise<GoogleCerts> | null = null;

export class AuthError extends Error {
  constructor() {
    super('Unauthorized');
    this.name = 'AuthError';
  }
}

export interface VerifiedFirebaseToken {
  uid: string;
  email: string | null;
  name: string | null;
}

export type TokenVerifier = (token: string) => Promise<VerifiedFirebaseToken>;
export type AppDb = typeof db;

export interface AppEnv {
  Variables: {
    verifyToken: TokenVerifier;
    getDb: () => Promise<AppDb>;
    getSavingsBatchRunner: () => Promise<SavingsBatchRunner>;
    passwordResetLinkGenerator: PasswordResetLinkGenerator;
    passwordResetMailer: PasswordResetMailer;
    firebaseUid: string;
    firebaseClaims: VerifiedFirebaseToken;
  };
}

function parseCacheMaxAge(cacheControl: string | null): number {
  if (!cacheControl) return FALLBACK_CACHE_SECONDS;
  const match = /(?:^|,\s*)max-age=(\d+)/i.exec(cacheControl);
  if (!match) return FALLBACK_CACHE_SECONDS;
  const seconds = Number(match[1]);
  return Number.isFinite(seconds) ? Math.max(0, seconds) : FALLBACK_CACHE_SECONDS;
}

async function fetchGoogleCerts(): Promise<GoogleCerts> {
  const response = await fetch(GOOGLE_CERTS_URL);
  if (!response.ok) {
    throw new Error(`Failed to fetch Google public certificates: ${response.status}`);
  }

  const certs = (await response.json()) as GoogleCerts;
  const maxAge = parseCacheMaxAge(response.headers.get('cache-control'));
  certsCache = { certs, expiresAt: Date.now() + maxAge * 1000 };
  return certs;
}

async function getGoogleCerts(kid: string): Promise<string> {
  const now = Date.now();
  if (certsCache && certsCache.expiresAt > now && certsCache.certs[kid]) {
    return certsCache.certs[kid];
  }

  if (!certsInflight) {
    certsInflight = fetchGoogleCerts().finally(() => {
      certsInflight = null;
    });
  }

  const certs = await certsInflight;
  const pem = certs[kid];
  if (!pem) {
    throw new AuthError();
  }
  return pem;
}

export async function verifyFirebaseIdToken(token: string): Promise<VerifiedFirebaseToken> {
  const projectId = process.env.FIREBASE_PROJECT_ID;
  if (!projectId) {
    throw new Error('FIREBASE_PROJECT_ID is not set');
  }

  let header: ReturnType<typeof decodeProtectedHeader>;
  try {
    header = decodeProtectedHeader(token);
  } catch {
    throw new AuthError();
  }

  if (header.alg !== 'RS256' || typeof header.kid !== 'string' || header.kid.length === 0) {
    throw new AuthError();
  }

  const pem = await getGoogleCerts(header.kid);
  let key: Awaited<ReturnType<typeof importX509>>;
  try {
    key = await importX509(pem, 'RS256');
  } catch {
    throw new AuthError();
  }

  let payload: JWTPayload;
  try {
    ({ payload } = await jwtVerify(token, key, {
      algorithms: ['RS256'],
      issuer: `https://securetoken.google.com/${projectId}`,
      audience: projectId,
      clockTolerance: CLOCK_TOLERANCE_SECONDS,
    }));
  } catch {
    throw new AuthError();
  }

  const nowSeconds = Math.floor(Date.now() / 1000);
  if (
    typeof payload.sub !== 'string' ||
    payload.sub.length === 0 ||
    typeof payload.iat !== 'number' ||
    payload.iat > nowSeconds + CLOCK_TOLERANCE_SECONDS ||
    typeof payload.auth_time !== 'number' ||
    payload.auth_time > nowSeconds + CLOCK_TOLERANCE_SECONDS
  ) {
    throw new AuthError();
  }

  return {
    uid: payload.sub,
    email: typeof payload.email === 'string' ? payload.email : null,
    name: typeof payload.name === 'string' ? payload.name : null,
  };
}

export async function authMiddleware(c: Context<AppEnv>, next: Next) {
  const authorization = c.req.header('Authorization');
  const match = /^Bearer\s+(.+)$/i.exec(authorization ?? '');
  if (!match) {
    throw new HTTPException(401, { message: 'Unauthorized' });
  }

  try {
    const claims = await c.get('verifyToken')(match[1].trim());
    c.set('firebaseUid', claims.uid);
    c.set('firebaseClaims', claims);
  } catch (err) {
    if (err instanceof AuthError) {
      throw new HTTPException(401, { message: 'Unauthorized' });
    }
    throw err;
  }

  await next();
}
