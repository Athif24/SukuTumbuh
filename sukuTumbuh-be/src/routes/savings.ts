import { Hono } from 'hono';
import { HTTPException } from 'hono/http-exception';
import type { z } from 'zod';

import type { AppEnv } from '../middleware/auth.js';
import { authMiddleware } from '../middleware/auth.js';
import {
  createEntry,
  createTarget,
  deleteEntry,
  deleteTarget,
  listEntries,
  listTargets,
  listTargetsResolved,
  updateTarget,
} from '../services/savings.js';
import {
  createEntrySchema,
  createTargetSchema,
  listEntriesQuerySchema,
  savingsIdSchema,
  savingsResolveSchema,
  updateTargetSchema,
} from '../validators/savings.js';

const savingsRoute = new Hono<AppEnv>();

savingsRoute.use('*', authMiddleware);

async function parseJsonBody(c: Parameters<typeof authMiddleware>[0]) {
  try {
    return await c.req.json();
  } catch {
    throw new HTTPException(400, { message: 'Invalid JSON body' });
  }
}

function parseOrThrow<T extends z.ZodTypeAny>(
  schema: T,
  value: unknown,
  message: string,
): z.infer<T> {
  const parsed = schema.safeParse(value);
  if (!parsed.success) {
    throw new HTTPException(400, { message });
  }
  return parsed.data;
}

savingsRoute.get('/targets', async (c) => {
  const db = await c.get('getDb')();
  const uid = c.get('firebaseUid');
  return c.json(await listTargets(db, uid));
});

savingsRoute.post('/targets/resolve', async (c) => {
  const body = parseOrThrow(savingsResolveSchema, await parseJsonBody(c), 'Invalid resolve request');

  const db = await c.get('getDb')();
  const uid = c.get('firebaseUid');
  return c.json(await listTargetsResolved(db, uid, body));
});

savingsRoute.post('/targets', async (c) => {
  const body = parseOrThrow(createTargetSchema, await parseJsonBody(c), 'Invalid target');

  const db = await c.get('getDb')();
  const uid = c.get('firebaseUid');
  const claims = c.get('firebaseClaims');
  const result = await createTarget(db, uid, claims, body);

  return c.json(result.data, result.status);
});

savingsRoute.patch('/targets/:id', async (c) => {
  const id = parseOrThrow(savingsIdSchema, c.req.param('id'), 'Invalid target id');
  const body = parseOrThrow(updateTargetSchema, await parseJsonBody(c), 'Invalid target');

  const db = await c.get('getDb')();
  const uid = c.get('firebaseUid');
  return c.json(await updateTarget(db, uid, id, body));
});

savingsRoute.delete('/targets/:id', async (c) => {
  const id = parseOrThrow(savingsIdSchema, c.req.param('id'), 'Invalid target id');

  const db = await c.get('getDb')();
  const uid = c.get('firebaseUid');
  await deleteTarget(db, uid, id);

  return c.body(null, 204);
});

savingsRoute.get('/targets/:id/entries', async (c) => {
  const id = parseOrThrow(savingsIdSchema, c.req.param('id'), 'Invalid target id');
  const query = parseOrThrow(listEntriesQuerySchema, c.req.query(), 'Invalid query parameters');

  const db = await c.get('getDb')();
  const uid = c.get('firebaseUid');
  return c.json(await listEntries(db, uid, id, query));
});

savingsRoute.post('/targets/:id/entries', async (c) => {
  const id = parseOrThrow(savingsIdSchema, c.req.param('id'), 'Invalid target id');
  const body = parseOrThrow(createEntrySchema, await parseJsonBody(c), 'Invalid entry');

  const db = await c.get('getDb')();
  const runner = await c.get('getSavingsBatchRunner')();
  const uid = c.get('firebaseUid');
  const claims = c.get('firebaseClaims');
  const result = await createEntry(db, runner, uid, claims, id, body);

  return c.json(result.data, result.status);
});

savingsRoute.delete('/entries/:id', async (c) => {
  const id = parseOrThrow(savingsIdSchema, c.req.param('id'), 'Invalid entry id');

  const db = await c.get('getDb')();
  const runner = await c.get('getSavingsBatchRunner')();
  const uid = c.get('firebaseUid');
  await deleteEntry(db, runner, uid, id);

  return c.body(null, 204);
});

export default savingsRoute;
