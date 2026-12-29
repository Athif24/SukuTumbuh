import { createHash } from 'node:crypto';

import { HTTPException } from 'hono/http-exception';

import type { SavingsBatchRunner } from '../db/runner.js';
import {
  buildPasswordResetEmailContent,
  type PasswordResetMailer,
  SmtpPasswordResetError,
  sanitizePasswordResetErrorCode,
} from './password-reset-mailer.js';

export const PASSWORD_RESET_NEUTRAL_MESSAGE =
  'Jika email terdaftar, tautan sudah dikirim. Cek Kotak Masuk, lalu folder Spam.';

export const PASSWORD_RESET_RATE_LIMIT_MESSAGE =
  'Terlalu banyak permintaan. Silakan coba lagi nanti.';

const FIREBASE_OOB_ASSERT_MESSAGE =
  'INTERNAL ASSERT FAILED: Unable to create the email action link';
const NEUTRAL_LINK_ERROR_CODES = new Set([
  'auth/email-not-found',
  'auth/user-not-found',
  'auth/user-disabled',
]);

const RATE_LIMIT_LOCK_KEY = 731_904_201;

const RATE_LIMIT_SQL = `
WITH params AS (
  SELECT $1::text AS email_hash, $2::text AS ip_hash, now() AS now_ts
),
stats AS (
  SELECT
    (
      SELECT MAX(a.created_at) + interval '60 seconds'
      FROM password_reset_attempts a, params p
      WHERE a.email_hash = p.email_hash
        AND a.created_at > p.now_ts - interval '60 seconds'
    ) AS cooldown_until,
    (
      SELECT MIN(a.created_at) + interval '1 hour'
      FROM password_reset_attempts a, params p
      WHERE a.email_hash = p.email_hash
        AND a.created_at > p.now_ts - interval '1 hour'
      HAVING COUNT(*) >= 5
    ) AS email_hour_until,
    (
      SELECT MIN(a.created_at) + interval '1 hour'
      FROM password_reset_attempts a, params p
      WHERE a.ip_hash = p.ip_hash
        AND a.created_at > p.now_ts - interval '1 hour'
      HAVING COUNT(*) >= 10
    ) AS ip_hour_until,
    (
      SELECT MIN(a.created_at) + interval '24 hours'
      FROM password_reset_attempts a, params p
      WHERE a.created_at > p.now_ts - interval '24 hours'
      HAVING COUNT(*) >= 100
    ) AS global_day_until
),
verdict AS (
  SELECT GREATEST(
    COALESCE((SELECT EXTRACT(EPOCH FROM (cooldown_until - now_ts)) FROM stats, params), 0),
    COALESCE((SELECT EXTRACT(EPOCH FROM (email_hour_until - now_ts)) FROM stats, params), 0),
    COALESCE((SELECT EXTRACT(EPOCH FROM (ip_hour_until - now_ts)) FROM stats, params), 0),
    COALESCE((SELECT EXTRACT(EPOCH FROM (global_day_until - now_ts)) FROM stats, params), 0)
  ) AS retry_seconds
),
inserted AS (
  INSERT INTO password_reset_attempts (email_hash, ip_hash)
  SELECT p.email_hash, p.ip_hash
  FROM params p, verdict v
  WHERE v.retry_seconds <= 0
  RETURNING 1
)
SELECT
  ((SELECT retry_seconds FROM verdict) > 0) AS limited,
  GREATEST(1, CEIL((SELECT retry_seconds FROM verdict)))::int AS retry_after,
  (SELECT COUNT(*)::int FROM inserted) AS inserted_count
`;

export interface PasswordResetLinkGenerator {
  createResetLink(email: string): Promise<string>;
}

type FirebaseAuthLike = {
  generatePasswordResetLink(email: string): Promise<string>;
};

type FirebaseModulesLike = {
  getApps: () => unknown[];
  initializeApp: (options: { credential: unknown }) => unknown;
  cert: (serviceAccount: {
    projectId: string;
    clientEmail: string;
    privateKey: string;
  }) => unknown;
  getAuth: (app: unknown) => FirebaseAuthLike;
};

class LinkPasswordResetError extends Error {
  readonly stage: 'config';
  readonly code: string;

  constructor(code: string) {
    super('Password reset link configuration failed');
    this.name = 'LinkPasswordResetError';
    this.stage = 'config';
    this.code = code;
  }
}

const defaultLoadFirebaseModules = async (): Promise<FirebaseModulesLike> => {
  const [{ getApps, initializeApp, cert }, { getAuth }] = await Promise.all([
    import('firebase-admin/app'),
    import('firebase-admin/auth'),
  ]);
  return {
    getApps: () => getApps(),
    initializeApp: (options) => initializeApp(options as Parameters<typeof initializeApp>[0]),
    cert: (serviceAccount) => cert(serviceAccount),
    getAuth: (app) => getAuth(app as Parameters<typeof getAuth>[0]),
  };
};

export function createFirebasePasswordResetLinkGenerator(options?: {
  env?: Record<string, string | undefined>;
  loadFirebase?: () => Promise<FirebaseModulesLike>;
}): PasswordResetLinkGenerator {
  let cachedAuth: FirebaseAuthLike | null = null;

  async function resolveAuth(): Promise<FirebaseAuthLike> {
    const env = options?.env ?? process.env;
    const projectId = env.FIREBASE_PROJECT_ID?.trim();
    const clientEmail = env.FIREBASE_CLIENT_EMAIL?.trim();
    const privateKeyRaw = env.FIREBASE_PRIVATE_KEY;
    if (!projectId || !clientEmail || !privateKeyRaw) {
      throw new LinkPasswordResetError('MISSING_ENV');
    }

    try {
      const modules = options?.loadFirebase
        ? await options.loadFirebase()
        : await defaultLoadFirebaseModules();
      const existing = modules.getApps()[0];
      const app =
        existing ??
        modules.initializeApp({
          credential: modules.cert({
            projectId,
            clientEmail,
            privateKey: privateKeyRaw.replace(/\\n/g, '\n'),
          }),
        });
      return modules.getAuth(app);
    } catch (err) {
      throw new LinkPasswordResetError(sanitizePasswordResetErrorCode(err));
    }
  }

  return {
    async createResetLink(email: string): Promise<string> {
      if (!cachedAuth) {
        cachedAuth = await resolveAuth();
      }
      return cachedAuth.generatePasswordResetLink(email);
    },
  };
}

export const firebasePasswordResetLinkGenerator: PasswordResetLinkGenerator =
  createFirebasePasswordResetLinkGenerator();

function isNeutralLinkError(err: unknown): boolean {
  if (typeof err !== 'object' || err === null) return false;
  const code = (err as { code?: unknown }).code;
  if (typeof code !== 'string') return false;
  if (NEUTRAL_LINK_ERROR_CODES.has(code)) return true;
  if (code === 'auth/internal-error') {
    return (err as { message?: unknown }).message === FIREBASE_OOB_ASSERT_MESSAGE;
  }
  return false;
}

function sha256Hex(value: string): string {
  return createHash('sha256').update(value, 'utf8').digest('hex');
}

export function extractClientIp(headers: { get(name: string): string | null }): string {
  const forwardedFirst = headers.get('x-forwarded-for')?.split(',')[0]?.trim();
  if (forwardedFirst) return forwardedFirst;
  const realIp = headers.get('x-real-ip')?.trim();
  if (realIp) return realIp;
  return 'unknown';
}

export function logPasswordResetFailure(
  stage: 'config' | 'link' | 'smtp' | 'db',
  err: unknown,
): void {
  const code = sanitizePasswordResetErrorCode(err);
  console.error(`[password-reset] gagal stage=${stage} code=${code}`);
}

async function checkPasswordResetRateLimit(
  runner: SavingsBatchRunner,
  email: string,
  ip: string,
): Promise<{ limited: boolean; retryAfter: number }> {
  try {
    const [, rows] = await runner.batch([
      { sql: `SELECT pg_advisory_xact_lock(${RATE_LIMIT_LOCK_KEY})`, params: [] },
      { sql: RATE_LIMIT_SQL, params: [sha256Hex(email), sha256Hex(ip)] },
    ]);
    const row = (rows?.[0] ?? {}) as Record<string, unknown>;
    const retryAfterNumber = Number(row.retry_after);
    const retryAfter =
      Number.isFinite(retryAfterNumber) && retryAfterNumber > 0
        ? Math.max(1, Math.ceil(retryAfterNumber))
        : 1;
    return { limited: row.limited === true, retryAfter };
  } catch (err) {
    logPasswordResetFailure('db', err);
    throw new HTTPException(500, { message: 'Internal Server Error' });
  }
}

export type RequestPasswordResetDeps = {
  runner: SavingsBatchRunner;
  linkGenerator: PasswordResetLinkGenerator;
  mailer: PasswordResetMailer;
};

export type RequestPasswordResetResult =
  | { status: 'ok' }
  | { status: 'rate_limited'; retryAfter: number };

export async function requestPasswordReset(
  deps: RequestPasswordResetDeps,
  input: { email: string; ip: string },
): Promise<RequestPasswordResetResult> {
  const email = input.email;
  const rateLimit = await checkPasswordResetRateLimit(deps.runner, email, input.ip);
  if (rateLimit.limited) {
    return { status: 'rate_limited', retryAfter: rateLimit.retryAfter };
  }

  let link: string;
  try {
    link = await deps.linkGenerator.createResetLink(email);
  } catch (err) {
    if (isNeutralLinkError(err)) {
      return { status: 'ok' };
    }
    const stage = err instanceof LinkPasswordResetError ? err.stage : 'link';
    logPasswordResetFailure(stage, err);
    throw new HTTPException(500, { message: 'Internal Server Error' });
  }

  try {
    const content = buildPasswordResetEmailContent(link);
    await deps.mailer.sendPasswordResetEmail({ to: email, ...content });
  } catch (err) {
    const stage = err instanceof SmtpPasswordResetError ? err.stage : 'smtp';
    logPasswordResetFailure(stage, err);
    throw new HTTPException(500, { message: 'Internal Server Error' });
  }

  return { status: 'ok' };
}
