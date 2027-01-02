import { Hono } from 'hono';
import { HTTPException } from 'hono/http-exception';
import type { z } from 'zod';

import type { AppEnv } from '../middleware/auth.js';
import { authMiddleware } from '../middleware/auth.js';
import {
  createTransaction,
  deleteTransaction,
  getTransactionsStatistics,
  getTransactionsSummary,
  getTransactionsSummaryResolved,
  listTransactions,
  updateTransaction,
} from '../services/transactions.js';
import {
  createTransactionSchema,
  listTransactionsQuerySchema,
  statisticsQuerySchema,
  summaryResolveSchema,
  transactionIdSchema,
  updateTransactionSchema,
} from '../validators/transactions.js';

const transactionsRoute = new Hono<AppEnv>();

transactionsRoute.use('*', authMiddleware);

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

transactionsRoute.post('/', async (c) => {
  const body = parseOrThrow(
    createTransactionSchema,
    await parseJsonBody(c),
    'Invalid transaction',
  );

  const db = await c.get('getDb')();
  const uid = c.get('firebaseUid');
  const claims = c.get('firebaseClaims');
  const result = await createTransaction(db, uid, claims, body);

  return c.json(result.data, result.status);
});

transactionsRoute.get('/summary', async (c) => {
  const db = await c.get('getDb')();
  const uid = c.get('firebaseUid');
  return c.json(await getTransactionsSummary(db, uid));
});

transactionsRoute.post('/summary', async (c) => {
  const body = parseOrThrow(
    summaryResolveSchema,
    await parseJsonBody(c),
    'Invalid summary resolve request',
  );

  const db = await c.get('getDb')();
  const uid = c.get('firebaseUid');
  return c.json(await getTransactionsSummaryResolved(db, uid, body));
});

transactionsRoute.get('/statistics', async (c) => {
  const query = parseOrThrow(
    statisticsQuerySchema,
    c.req.query(),
    'Invalid query parameters',
  );

  const db = await c.get('getDb')();
  const uid = c.get('firebaseUid');
  return c.json(await getTransactionsStatistics(db, uid, query));
});

transactionsRoute.get('/', async (c) => {
  const query = parseOrThrow(
    listTransactionsQuerySchema,
    c.req.query(),
    'Invalid query parameters',
  );

  const db = await c.get('getDb')();
  const uid = c.get('firebaseUid');
  return c.json(await listTransactions(db, uid, query));
});

transactionsRoute.patch('/:id', async (c) => {
  const id = parseOrThrow(transactionIdSchema, c.req.param('id'), 'Invalid transaction id');
  const body = parseOrThrow(
    updateTransactionSchema,
    await parseJsonBody(c),
    'Invalid transaction',
  );

  const db = await c.get('getDb')();
  const uid = c.get('firebaseUid');
  return c.json(await updateTransaction(db, uid, id, body));
});

transactionsRoute.delete('/:id', async (c) => {
  const id = parseOrThrow(transactionIdSchema, c.req.param('id'), 'Invalid transaction id');

  const db = await c.get('getDb')();
  const uid = c.get('firebaseUid');
  await deleteTransaction(db, uid, id);

  return c.body(null, 204);
});

export default transactionsRoute;
