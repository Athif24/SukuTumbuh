import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { after, before, describe, it } from 'node:test';
import { fileURLToPath } from 'node:url';

import { PGlite } from '@electric-sql/pglite';
import { drizzle } from 'drizzle-orm/pglite';

import * as schema from '../db/schema.js';
import { createApp } from '../index.js';
import { AuthError, type AppDb, type VerifiedFirebaseToken } from '../middleware/auth.js';
import { encodeCursor } from '../validators/transactions.js';

const DRIZZLE_DIR = fileURLToPath(new URL('../../drizzle/', import.meta.url));
const TOKEN_A = 'token-user-a';
const TOKEN_B = 'token-user-b';
const CLAIMS: Record<string, VerifiedFirebaseToken> = {
  [TOKEN_A]: { uid: 'user-a', email: 'a@example.com', name: 'User A' },
  [TOKEN_B]: { uid: 'user-b', email: 'b@example.com', name: 'User B' },
};

type TestDb = { client: PGlite; db: AppDb };
type TransactionDto = {
  id: string;
  type: 'income' | 'expense';
  amount: number;
  description: string;
  date: string;
  createdAt: string;
};
type ListResponse = { items: TransactionDto[]; nextCursor: string | null };
type SummaryResponse = {
  totalIncome: number;
  totalExpense: number;
  totalSavings: number;
  balance: number;
};

async function asJson<T>(res: Response): Promise<T> {
  return (await res.json()) as T;
}

async function createTestDb(): Promise<TestDb> {
  const client = new PGlite();
  const files = readdirSync(DRIZZLE_DIR)
    .filter((file) => /^\d{4}_.*\.sql$/.test(file))
    .sort();

  for (const file of files) {
    const sql = readFileSync(fileURLToPath(new URL(`../../drizzle/${file}`, import.meta.url)), 'utf8');
    for (const statement of sql.split('--> statement-breakpoint')) {
      const trimmed = statement.trim();
      if (trimmed) await client.exec(trimmed);
    }
  }

  return { client, db: drizzle(client, { schema }) as unknown as AppDb };
}

function createTestApp(db: AppDb) {
  return createApp({
    verifyToken: async (token) => {
      const claims = CLAIMS[token];
      if (!claims) throw new AuthError();
      return claims;
    },
    getDb: async () => db,
  });
}

function headers(token?: string) {
  return {
    ...(token ? { Authorization: `Bearer ${token}` } : {}),
    'Content-Type': 'application/json',
  };
}

const SAMPLE = {
  type: 'income',
  amount: 150000,
  description: 'Gaji',
  date: '2026-12-25',
};

function post(app: ReturnType<typeof createApp>, token: string | undefined, body: unknown) {
  return app.request('/transactions', {
    method: 'POST',
    headers: headers(token),
    body: JSON.stringify(body),
  });
}

function patch(
  app: ReturnType<typeof createApp>,
  token: string | undefined,
  id: string,
  body: unknown,
) {
  return app.request(`/transactions/${id}`, {
    method: 'PATCH',
    headers: headers(token),
    body: JSON.stringify(body),
  });
}

function remove(app: ReturnType<typeof createApp>, token: string | undefined, id: string) {
  return app.request(`/transactions/${id}`, {
    method: 'DELETE',
    headers: headers(token),
  });
}

async function countTransactions(client: PGlite, userId: string) {
  const result = await client.query<{ count: number }>(
    'SELECT count(*)::int AS count FROM transactions WHERE user_id = $1',
    [userId],
  );
  return result.rows[0].count;
}

let testDb: TestDb;

before(async () => {
  testDb = await createTestDb();
});

after(async () => {
  await testDb.client.close();
});

describe('transactions — auth (401)', () => {
  it('semua endpoint menolak tanpa Authorization', async () => {
    const app = createTestApp(testDb.db);
    const id = '00000000-0000-4000-8000-000000000001';

    const responses = [
      await post(app, undefined, SAMPLE),
      await app.request('/transactions'),
      await app.request('/transactions/summary'),
      await patch(app, undefined, id, { amount: 1000 }),
      await remove(app, undefined, id),
    ];

    for (const res of responses) {
      assert.equal(res.status, 401);
      assert.deepEqual(await res.json(), { error: 'Unauthorized' });
    }
  });

  it('semua endpoint menolak token yang ditolak verifier', async () => {
    const app = createTestApp(testDb.db);
    const id = '00000000-0000-4000-8000-000000000001';

    const responses = [
      await post(app, 'invalid', SAMPLE),
      await app.request('/transactions', { headers: headers('invalid') }),
      await app.request('/transactions/summary', { headers: headers('invalid') }),
      await patch(app, 'invalid', id, { amount: 1000 }),
      await remove(app, 'invalid', id),
    ];

    for (const res of responses) assert.equal(res.status, 401);
  });
});

describe('transactions — validasi (400)', () => {
  it('POST menolak JSON rusak dan field tidak valid', async () => {
    const app = createTestApp(testDb.db);

    const badJson = await app.request('/transactions', {
      method: 'POST',
      headers: headers(TOKEN_A),
      body: '{',
    });
    assert.equal(badJson.status, 400);

    const invalidBodies = [
      { ...SAMPLE, type: 'transfer' },
      { ...SAMPLE, amount: 0 },
      { ...SAMPLE, amount: -100 },
      { ...SAMPLE, amount: 1.5 },
      { ...SAMPLE, amount: '150000' },
      { ...SAMPLE, amount: 1_000_000_000_001 },
      { ...SAMPLE, description: '   ' },
      { ...SAMPLE, description: 'a'.repeat(101) },
      { ...SAMPLE, date: '2026-02-30' },
      { ...SAMPLE, date: '2026-13-01' },
      { ...SAMPLE, date: '2026-12-25T00:00:00Z' },
      { ...SAMPLE, date: '1899-12-31' },
      { ...SAMPLE, date: '2101-01-01' },
      { ...SAMPLE, extra: true },
    ];

    for (const body of invalidBodies) {
      const res = await post(app, TOKEN_A, body);
      assert.equal(res.status, 400, JSON.stringify(body));
    }
  });

  it('GET menolak query type/limit/cursor tidak valid', async () => {
    const app = createTestApp(testDb.db);
    const badQueries = [
      '?type=transfer',
      '?type=',
      '?limit=0',
      '?limit=101',
      '?limit=abc',
      '?limit=1.5',
      '?cursor=not-base64-json',
      `?cursor=${encodeURIComponent(encodeCursor({ date: '2026-02-30', createdAt: '2026-12-25T10:00:00.000Z', id: '00000000-0000-4000-8000-000000000001' }))}`,
    ];

    for (const query of badQueries) {
      const res = await app.request(`/transactions${query}`, { headers: headers(TOKEN_A) });
      assert.equal(res.status, 400, query);
    }
  });

  it('PATCH/DELETE menolak id bukan uuid dan PATCH menolak body kosong', async () => {
    const app = createTestApp(testDb.db);
    const uuid = '00000000-0000-4000-8000-000000000001';

    assert.equal((await patch(app, TOKEN_A, 'bukan-uuid', { amount: 100 })).status, 400);
    assert.equal((await remove(app, TOKEN_A, 'bukan-uuid')).status, 400);
    assert.equal((await patch(app, TOKEN_A, uuid, {})).status, 400);
    assert.equal((await patch(app, TOKEN_A, uuid, { unknown: 1 })).status, 400);
  });
});

describe('transactions — CRUD & auto-ensure user', () => {
  it('POST membuat baris users otomatis, lalu GET/PATCH/DELETE bekerja', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);

    assert.equal(await countTransactions(client, 'user-a'), 0);
    const createdRes = await post(app, TOKEN_A, SAMPLE);
    assert.equal(createdRes.status, 201);
    const created = await asJson<TransactionDto>(createdRes);
    assert.equal(created.type, 'income');
    assert.equal(created.amount, 150000);
    assert.equal(created.description, 'Gaji');
    assert.equal(created.date, '2026-12-25');
    assert.match(created.id, /^[0-9a-f-]{36}$/);

    const userRows = await client.query('SELECT firebase_uid FROM users WHERE firebase_uid = $1', ['user-a']);
    assert.equal(userRows.rowCount, 1);

    const list = await asJson<ListResponse>(
      await app.request('/transactions', { headers: headers(TOKEN_A) }),
    );
    assert.equal(list.items.length, 1);
    assert.equal(list.nextCursor, null);

    const patchedRes = await patch(app, TOKEN_A, created.id, {
      type: 'expense',
      amount: 75000,
      description: '  Makan  ',
    });
    assert.equal(patchedRes.status, 200);
    const patched = await asJson<TransactionDto>(patchedRes);
    assert.equal(patched.type, 'expense');
    assert.equal(patched.amount, 75000);
    assert.equal(patched.description, 'Makan');

    assert.equal((await remove(app, TOKEN_A, created.id)).status, 204);
    const listAfterDelete = await asJson<ListResponse>(
      await app.request('/transactions', { headers: headers(TOKEN_A) }),
    );
    assert.equal(listAfterDelete.items.length, 0);
    assert.equal((await patch(app, TOKEN_A, created.id, { amount: 100 })).status, 404);
    assert.equal((await remove(app, TOKEN_A, created.id)).status, 404);
    assert.deepEqual(
      await asJson<SummaryResponse>(
        await app.request('/transactions/summary', { headers: headers(TOKEN_A) }),
      ),
      { totalIncome: 0, totalExpense: 0, totalSavings: 0, balance: 0 },
    );

    await client.close();
  });
});

describe('transactions — isolasi antar user', () => {
  it('user lain tidak bisa melihat/mengubah/menghapus dan tidak ikut summary', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);

    const a = await asJson<TransactionDto>(await post(app, TOKEN_A, SAMPLE));
    const b = await asJson<TransactionDto>(
      await post(app, TOKEN_B, { ...SAMPLE, amount: 999 }),
    );

    const listA = await asJson<ListResponse>(
      await app.request('/transactions', { headers: headers(TOKEN_A) }),
    );
    assert.deepEqual(listA.items.map((item) => item.id), [a.id]);

    assert.equal((await patch(app, TOKEN_A, b.id, { amount: 1 })).status, 404);
    assert.equal((await remove(app, TOKEN_A, b.id)).status, 404);

    assert.deepEqual(
      await asJson<SummaryResponse>(
        await app.request('/transactions/summary', { headers: headers(TOKEN_A) }),
      ),
      { totalIncome: 150000, totalExpense: 0, totalSavings: 0, balance: 150000 },
    );
    assert.equal(await countTransactions(client, 'user-b'), 1);

    await client.close();
  });
});

describe('transactions — pagination stabil', () => {
  it('urut date DESC, created_at DESC, id DESC tanpa duplikat/lewat', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);
    await db.insert(schema.users).values({
      firebaseUid: 'user-a',
      email: 'a@example.com',
      name: 'User A',
    });

    const sameTime = new Date('2026-12-25T10:00:00.000Z');
    const rows = [
      { id: '00000000-0000-4000-8000-000000000001', date: '2026-12-20', createdAt: sameTime, type: 'income' as const, amount: 10 },
      { id: '00000000-0000-4000-8000-000000000002', date: '2026-12-25', createdAt: sameTime, type: 'expense' as const, amount: 20 },
      { id: '00000000-0000-4000-8000-000000000003', date: '2026-12-25', createdAt: sameTime, type: 'income' as const, amount: 30 },
      { id: '00000000-0000-4000-8000-000000000004', date: '2026-12-25', createdAt: new Date('2026-12-25T09:00:00.000Z'), type: 'income' as const, amount: 40 },
      { id: '00000000-0000-4000-8000-000000000005', date: '2026-12-26', createdAt: sameTime, type: 'expense' as const, amount: 50 },
    ];
    for (const row of rows) {
      await db.insert(schema.transactions).values({
        ...row,
        userId: 'user-a',
        description: `Item ${row.amount}`,
      });
    }

    const expected = [
      '00000000-0000-4000-8000-000000000005',
      '00000000-0000-4000-8000-000000000003',
      '00000000-0000-4000-8000-000000000002',
      '00000000-0000-4000-8000-000000000004',
      '00000000-0000-4000-8000-000000000001',
    ];

    const collected: string[] = [];
    let cursor: string | null = null;
    do {
      const url: string = `/transactions?limit=2${cursor ? `&cursor=${encodeURIComponent(cursor)}` : ''}`;
      const page: ListResponse = await asJson<ListResponse>(
        await app.request(url, { headers: headers(TOKEN_A) }),
      );
      assert.ok(page.items.length <= 2);
      collected.push(...page.items.map((item) => item.id));
      cursor = page.nextCursor;
    } while (cursor);

    assert.deepEqual(collected, expected);

    const incomes = await asJson<ListResponse>(
      await app.request('/transactions?type=income&limit=2', { headers: headers(TOKEN_A) }),
    );
    assert.equal(incomes.items.length, 2);
    assert.ok(incomes.nextCursor);
    const nextIncomes = await asJson<ListResponse>(
      await app.request(
        `/transactions?type=income&limit=2&cursor=${encodeURIComponent(incomes.nextCursor)}`,
        { headers: headers(TOKEN_A) },
      ),
    );
    assert.deepEqual(
      [...incomes.items, ...nextIncomes.items].map((item) => item.type),
      ['income', 'income', 'income'],
    );
    assert.equal(nextIncomes.nextCursor, null);

    await client.close();
  });
});

describe('transactions — summary', () => {
  it('menghitung totalIncome, totalExpense, balance dengan benar', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);

    await post(app, TOKEN_A, { ...SAMPLE, amount: 100000 });
    await post(app, TOKEN_A, { ...SAMPLE, type: 'expense', amount: 35000 });
    await post(app, TOKEN_A, { ...SAMPLE, type: 'expense', amount: 15000 });

    assert.deepEqual(
      await asJson<SummaryResponse>(
        await app.request('/transactions/summary', { headers: headers(TOKEN_A) }),
      ),
      { totalIncome: 100000, totalExpense: 50000, totalSavings: 0, balance: 50000 },
    );

    await post(app, TOKEN_A, { ...SAMPLE, type: 'expense', amount: 90000 });
    assert.deepEqual(
      await asJson<SummaryResponse>(
        await app.request('/transactions/summary', { headers: headers(TOKEN_A) }),
      ),
      { totalIncome: 100000, totalExpense: 140000, totalSavings: 0, balance: -40000 },
    );

    await client.close();
  });
});

describe('transactions — cascade DELETE /me', () => {
  it('DELETE /me menghapus transaksi user tersebut, transaksi user lain tetap ada', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);

    await post(app, TOKEN_A, SAMPLE);
    await post(app, TOKEN_A, { ...SAMPLE, type: 'expense', amount: 20000 });
    await post(app, TOKEN_B, { ...SAMPLE, amount: 777000 });

    assert.equal(await countTransactions(client, 'user-a'), 2);
    assert.equal(await countTransactions(client, 'user-b'), 1);

    const deleteMe = await app.request('/me', { method: 'DELETE', headers: headers(TOKEN_A) });
    assert.equal(deleteMe.status, 204);

    assert.equal(await countTransactions(client, 'user-a'), 0);
    assert.equal(await countTransactions(client, 'user-b'), 1);

    const listB = await asJson<ListResponse>(
      await app.request('/transactions', { headers: headers(TOKEN_B) }),
    );
    assert.equal(listB.items.length, 1);
    assert.equal(listB.items[0].amount, 777000);
    assert.deepEqual(
      await asJson<SummaryResponse>(
        await app.request('/transactions/summary', { headers: headers(TOKEN_B) }),
      ),
      { totalIncome: 777000, totalExpense: 0, totalSavings: 0, balance: 777000 },
    );

    await client.close();
  });
});

describe('transactions — idempotensi POST (id dari client)', () => {
  const IDEMPOTENCY_ID = '11111111-1111-4111-8111-111111111111';

  function createConcurrentApp(db: AppDb) {
    let release!: () => void;
    const gate = new Promise<void>((resolve) => {
      release = resolve;
    });
    let getDbCalls = 0;

    const app = createApp({
      verifyToken: async (token) => {
        const claims = CLAIMS[token];
        if (!claims) throw new AuthError();
        return claims;
      },
      getDb: async () => {
        getDbCalls++;
        if (getDbCalls === 2) release();
        await gate;
        return db;
      },
    });
    return app;
  }

  it('id baru -> 201, tersimpan dengan id kiriman dan users otomatis', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);

    const res = await post(app, TOKEN_A, { ...SAMPLE, id: IDEMPOTENCY_ID });
    assert.equal(res.status, 201);
    const created = await asJson<TransactionDto>(res);
    assert.equal(created.id, IDEMPOTENCY_ID);
    assert.equal(created.amount, SAMPLE.amount);
    assert.equal(created.description, SAMPLE.description);
    assert.equal(created.date, SAMPLE.date);
    assert.equal(await countTransactions(client, 'user-a'), 1);

    await client.close();
  });

  it('replay id sama oleh user sama -> 200 data tersimpan, tidak menimpa', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);

    const firstRes = await post(app, TOKEN_A, { ...SAMPLE, id: IDEMPOTENCY_ID });
    assert.equal(firstRes.status, 201);
    const first = await asJson<TransactionDto>(firstRes);

    const replayRes = await post(app, TOKEN_A, {
      id: IDEMPOTENCY_ID,
      type: 'expense',
      amount: 999,
      description: 'Body baru diabaikan',
      date: '2026-12-26',
    });
    assert.equal(replayRes.status, 200);
    assert.deepEqual(await asJson<TransactionDto>(replayRes), first);
    assert.equal(await countTransactions(client, 'user-a'), 1);

    const list = await asJson<ListResponse>(
      await app.request('/transactions', { headers: headers(TOKEN_A) }),
    );
    assert.deepEqual(list.items, [first]);

    await client.close();
  });

  it('id milik user lain -> 409 tanpa membocorkan data', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);

    const firstRes = await post(app, TOKEN_A, { ...SAMPLE, id: IDEMPOTENCY_ID });
    assert.equal(firstRes.status, 201);
    const first = await asJson<TransactionDto>(firstRes);

    const conflictRes = await post(app, TOKEN_B, {
      ...SAMPLE,
      id: IDEMPOTENCY_ID,
      amount: 777000,
      description: 'Rahasia user B',
    });
    assert.equal(conflictRes.status, 409);
    assert.deepEqual(await asJson<Record<string, unknown>>(conflictRes), {
      error: 'Conflict',
    });
    assert.equal(await countTransactions(client, 'user-a'), 1);
    assert.equal(await countTransactions(client, 'user-b'), 0);

    const listA = await asJson<ListResponse>(
      await app.request('/transactions', { headers: headers(TOKEN_A) }),
    );
    assert.deepEqual(listA.items, [first]);

    await client.close();
  });

  it('tanpa id -> 201 UUID otomatis (perilaku lama tetap jalan)', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);

    const res = await post(app, TOKEN_A, SAMPLE);
    assert.equal(res.status, 201);
    const created = await asJson<TransactionDto>(res);
    assert.match(created.id, /^[0-9a-f-]{36}$/);
    assert.notEqual(created.id, IDEMPOTENCY_ID);
    assert.equal(await countTransactions(client, 'user-a'), 1);

    await client.close();
  });

  it('id tidak valid dan body tidak valid -> 400', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);

    for (const id of ['bukan-uuid', '', null, 123, '11111111-1111-4111-8111-11111111111Z']) {
      const res = await post(app, TOKEN_A, { ...SAMPLE, id });
      assert.equal(res.status, 400, JSON.stringify(id));
    }

    for (const body of [
      { ...SAMPLE, id: IDEMPOTENCY_ID, amount: 0 },
      { ...SAMPLE, id: IDEMPOTENCY_ID, description: '   ' },
      { ...SAMPLE, id: IDEMPOTENCY_ID, extra: true },
    ]) {
      assert.equal((await post(app, TOKEN_A, body)).status, 400, JSON.stringify(body));
    }

    assert.equal(await countTransactions(client, 'user-a'), 0);
    await client.close();
  });

  it('request bersamaan id sama oleh user sama -> tepat satu baris, 201 + 200', async () => {
    const { db, client } = await createTestDb();
    const app = createConcurrentApp(db);

    const [first, second] = await Promise.all([
      post(app, TOKEN_A, { ...SAMPLE, id: IDEMPOTENCY_ID }),
      post(app, TOKEN_A, {
        ...SAMPLE,
        id: IDEMPOTENCY_ID,
        amount: 999,
        description: 'Duplikat bersamaan',
      }),
    ]);
    assert.deepEqual([first.status, second.status].sort(), [200, 201]);
    assert.deepEqual(await asJson<TransactionDto>(first), await asJson<TransactionDto>(second));
    assert.equal(await countTransactions(client, 'user-a'), 1);

    await client.close();
  });

  it('request bersamaan id sama oleh user berbeda -> tepat satu baris, 201 + 409', async () => {
    const { db, client } = await createTestDb();
    const app = createConcurrentApp(db);

    const [first, second] = await Promise.all([
      post(app, TOKEN_A, { ...SAMPLE, id: IDEMPOTENCY_ID }),
      post(app, TOKEN_B, { ...SAMPLE, id: IDEMPOTENCY_ID, amount: 777000 }),
    ]);
    assert.deepEqual([first.status, second.status].sort(), [201, 409]);

    const winner = first.status === 201 ? first : second;
    const loser = first.status === 409 ? first : second;
    assert.equal((await asJson<TransactionDto>(winner)).id, IDEMPOTENCY_ID);
    assert.deepEqual(await asJson<Record<string, unknown>>(loser), { error: 'Conflict' });
    assert.equal(
      (await countTransactions(client, 'user-a')) + (await countTransactions(client, 'user-b')),
      1,
    );

    await client.close();
  });
});
