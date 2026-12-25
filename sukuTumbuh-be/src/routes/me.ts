import { eq } from 'drizzle-orm';
import { Hono } from 'hono';
import { HTTPException } from 'hono/http-exception';
import { z } from 'zod';

import type { AppEnv } from '../middleware/auth.js';
import { authMiddleware } from '../middleware/auth.js';
import { users } from '../db/schema.js';

const updateNameSchema = z
  .object({
    name: z.string().trim().min(1).max(100),
  })
  .strict();

const meRoute = new Hono<AppEnv>();

meRoute.use('*', authMiddleware);

function toResponse(user: typeof users.$inferSelect) {
  return {
    firebaseUid: user.firebaseUid,
    email: user.email,
    name: user.name,
    createdAt: user.createdAt,
  };
}

meRoute.get('/', async (c) => {
  const db = await c.get('getDb')();
  const uid = c.get('firebaseUid');
  const claims = c.get('firebaseClaims');

  await db
    .insert(users)
    .values({ firebaseUid: uid, email: claims.email, name: claims.name })
    .onConflictDoNothing({ target: users.firebaseUid });

  const [user] = await db
    .select()
    .from(users)
    .where(eq(users.firebaseUid, uid))
    .limit(1);

  if (!user) {
    throw new HTTPException(500, { message: 'Failed to load user profile' });
  }

  return c.json(toResponse(user));
});

meRoute.patch('/', async (c) => {
  let body: unknown;
  try {
    body = await c.req.json();
  } catch {
    throw new HTTPException(400, { message: 'Invalid JSON body' });
  }

  const parsed = updateNameSchema.safeParse(body);
  if (!parsed.success) {
    throw new HTTPException(400, { message: 'Invalid name' });
  }

  const db = await c.get('getDb')();
  const uid = c.get('firebaseUid');
  const [user] = await db
    .update(users)
    .set({ name: parsed.data.name })
    .where(eq(users.firebaseUid, uid))
    .returning();

  if (!user) {
    throw new HTTPException(404, { message: 'User profile not found' });
  }

  return c.json(toResponse(user));
});

meRoute.delete('/', async (c) => {
  const db = await c.get('getDb')();
  const uid = c.get('firebaseUid');
  await db.delete(users).where(eq(users.firebaseUid, uid));

  return c.body(null, 204);
});

export default meRoute;
