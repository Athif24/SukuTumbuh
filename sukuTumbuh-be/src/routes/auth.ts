import { Hono } from 'hono';
import { HTTPException } from 'hono/http-exception';

import type { SavingsBatchRunner } from '../db/runner.js';
import type { AppEnv } from '../middleware/auth.js';
import {
  extractClientIp,
  logPasswordResetFailure,
  PASSWORD_RESET_NEUTRAL_MESSAGE,
  PASSWORD_RESET_RATE_LIMIT_MESSAGE,
  requestPasswordReset,
} from '../services/password-reset.js';
import { forgotPasswordSchema } from '../validators/auth.js';

const authRoute = new Hono<AppEnv>();

// Publik tanpa authMiddleware: kepemilikan akun diverifikasi lewat tautan email.
authRoute.post('/forgot-password', async (c) => {
  let rawBody: unknown;
  try {
    rawBody = await c.req.json();
  } catch {
    throw new HTTPException(400, { message: 'Invalid email or request body' });
  }

  const parsed = forgotPasswordSchema.safeParse(rawBody);
  if (!parsed.success) {
    throw new HTTPException(400, { message: 'Invalid email or request body' });
  }

  let runner: SavingsBatchRunner;
  try {
    runner = await c.get('getSavingsBatchRunner')();
  } catch (err) {
    logPasswordResetFailure('db', err);
    throw new HTTPException(500, { message: 'Internal Server Error' });
  }

  const result = await requestPasswordReset(
    {
      runner,
      linkGenerator: c.get('passwordResetLinkGenerator'),
      mailer: c.get('passwordResetMailer'),
    },
    { email: parsed.data.email, ip: extractClientIp(c.req.raw.headers) },
  );

  if (result.status === 'rate_limited') {
    c.header('Retry-After', String(result.retryAfter));
    return c.json(
      { error: PASSWORD_RESET_RATE_LIMIT_MESSAGE, retryAfter: result.retryAfter },
      429,
    );
  }

  return c.json({ message: PASSWORD_RESET_NEUTRAL_MESSAGE }, 200);
});

export default authRoute;
