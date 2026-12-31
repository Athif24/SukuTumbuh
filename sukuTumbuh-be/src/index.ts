import { Hono } from 'hono';
import { secureHeaders } from 'hono/secure-headers';

import { type AppDb, type AppEnv, type TokenVerifier, verifyFirebaseIdToken } from './middleware/auth.js';
import { errorHandler } from './middleware/error-handler.js';
import type { SavingsBatchRunner } from './db/runner.js';
import {
  type PasswordResetMailer,
  smtpPasswordResetMailer,
} from './services/password-reset-mailer.js';
import {
  firebasePasswordResetLinkGenerator,
  type PasswordResetLinkGenerator,
} from './services/password-reset.js';
import authRoute from './routes/auth.js';
import healthRoute from './routes/health.js';
import meRoute from './routes/me.js';
import savingsRoute from './routes/savings.js';
import transactionsRoute from './routes/transactions.js';

export interface AppDeps {
  verifyToken?: TokenVerifier;
  getDb?: () => Promise<AppDb>;
  getSavingsBatchRunner?: () => Promise<SavingsBatchRunner>;
  passwordResetLinkGenerator?: PasswordResetLinkGenerator;
  passwordResetMailer?: PasswordResetMailer;
}

const defaultGetDb = async (): Promise<AppDb> => (await import('./db/index.js')).db;
const defaultGetSavingsBatchRunner = async (): Promise<SavingsBatchRunner> =>
  (await import('./db/index.js')).savingsBatchRunner;

function safeLogPath(path: string): string {
  const cleaned = path.replace(/[^A-Za-z0-9_./-]/g, '_');
  return cleaned.length <= 128 ? cleaned : `${cleaned.slice(0, 128)}...`;
}

export function createApp(deps: AppDeps = {}) {
  const app = new Hono<AppEnv>();

  app.use('*', secureHeaders());
  // Logger minimal: method + pathname (tanpa query string) + status + durasi.
  // Tidak mencatat header, body, token, atau email.
  app.use('*', async (c, next) => {
    const startedAt = Date.now();
    await next();
    const durationMs = Date.now() - startedAt;
    console.info(
      `[http] method=${c.req.method} path=${safeLogPath(c.req.path)} status=${c.res.status} durationMs=${durationMs}`,
    );
  });
  app.use('*', async (c, next) => {
    c.set('verifyToken', deps.verifyToken ?? verifyFirebaseIdToken);
    c.set('getDb', deps.getDb ?? defaultGetDb);
    c.set('getSavingsBatchRunner', deps.getSavingsBatchRunner ?? defaultGetSavingsBatchRunner);
    c.set(
      'passwordResetLinkGenerator',
      deps.passwordResetLinkGenerator ?? firebasePasswordResetLinkGenerator,
    );
    c.set('passwordResetMailer', deps.passwordResetMailer ?? smtpPasswordResetMailer);
    await next();
  });
  app.onError(errorHandler);

  app.route('/', healthRoute);
  app.route('/api/auth', authRoute);
  app.route('/me', meRoute);
  app.route('/transactions', transactionsRoute);
  app.route('/savings', savingsRoute);

  return app;
}

export default createApp();
