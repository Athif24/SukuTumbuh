import { Hono } from 'hono';
import { logger } from 'hono/logger';

import { type AppDb, type AppEnv, type TokenVerifier, verifyFirebaseIdToken } from './middleware/auth.js';
import { errorHandler } from './middleware/error-handler.js';
import healthRoute from './routes/health.js';
import meRoute from './routes/me.js';

export interface AppDeps {
  verifyToken?: TokenVerifier;
  getDb?: () => Promise<AppDb>;
}

const defaultGetDb = async (): Promise<AppDb> => (await import('./db/index.js')).db;

export function createApp(deps: AppDeps = {}) {
  const app = new Hono<AppEnv>();

  app.use('*', logger());
  app.use('*', async (c, next) => {
    c.set('verifyToken', deps.verifyToken ?? verifyFirebaseIdToken);
    c.set('getDb', deps.getDb ?? defaultGetDb);
    await next();
  });
  app.onError(errorHandler);

  app.route('/', healthRoute);
  app.route('/me', meRoute);

  return app;
}

export default createApp();
