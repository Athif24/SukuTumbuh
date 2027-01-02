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

describe('transactions â€” auth (401)', () => {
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

describe('transactions â€” validasi (400)', () => {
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

describe('transactions â€” CRUD & auto-ensure user', () => {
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

describe('transactions â€” isolasi antar user', () => {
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

describe('transactions â€” pagination stabil', () => {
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

describe('transactions â€” summary', () => {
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

describe('transactions â€” cascade DELETE /me', () => {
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

describe('transactions â€” idempotensi POST (id dari client)', () => {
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

describe('transactions -- statistics', () => {
  type TopExpense = { id: string; description: string; amount: number; date: string };
  type StatisticsResponse = {
    month: string;
    today: string;
    firstTransactionDate: string | null;
    selected: { from: string; to: string; totalIncome: number; totalExpense: number };
    weekDivisor: number;
    threeMonths: {
      from: string;
      to: string;
      totalIncome: number;
      totalExpense: number;
      divisor: number;
    };
    topExpenses: TopExpense[];
  };

  function getStats(app: ReturnType<typeof createApp>, token: string | undefined, query: string) {
    return app.request(`/transactions/statistics?${query}`, { headers: headers(token) });
  }

  it('menolak tanpa auth / token invalid (401)', async () => {
    const app = createTestApp(testDb.db);
    const noAuth = await app.request('/transactions/statistics?month=2026-12&today=2026-12-27');
    const badAuth = await getStats(app, 'invalid', 'month=2026-12&today=2026-12-27');
    assert.equal(noAuth.status, 401);
    assert.equal(badAuth.status, 401);
  });

  it('menolak query tidak valid dan bulan setelah bulan today (400)', async () => {
    const app = createTestApp(testDb.db);
    const badQueries = [
      '',
      'month=2026-12',
      'today=2026-12-27',
      'month=2026-2&today=2026-12-27',
      'month=2026-13&today=2026-12-27',
      'month=202612&today=2026-12-27',
      'month=2026-12&today=2026-2-30',
      'month=2026-12&today=2026-12-32',
      'month=2027-01&today=2026-12-27', // month setelah bulan today
      'month=2026-12&today=2026-11-30', // month setelah bulan today
    ];
    for (const query of badQueries) {
      const res = await getStats(app, TOKEN_A, query);
      assert.equal(res.status, 400, query);
    }
  });

  it('weekDivisor untuk today tanggal 1,7,8,22,29,31 (bulan berjalan)', async () => {
    const app = createTestApp(testDb.db);
    const cases = [
      { today: '2026-12-01', expected: 1 },
      { today: '2026-12-07', expected: 1 },
      { today: '2026-12-08', expected: 2 },
      { today: '2026-12-22', expected: 4 },
      { today: '2026-12-29', expected: 4 },
      { today: '2026-12-31', expected: 4 },
    ];
    for (const c of cases) {
      const res = await getStats(app, TOKEN_A, `month=2026-12&today=${c.today}`);
      assert.equal(res.status, 200, c.today);
      const body = await asJson<StatisticsResponse>(res);
      assert.equal(body.weekDivisor, c.expected, c.today);
      assert.equal(body.selected.to, c.today);
      assert.equal(body.selected.from, '2026-12-01');
    }
  });

  it('firstTransactionDate null saat user belum punya transaksi; divisor 1', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);

    const res = await getStats(app, TOKEN_A, 'month=2026-12&today=2026-12-27');
    assert.equal(res.status, 200);
    const body = await asJson<StatisticsResponse>(res);
    assert.equal(body.firstTransactionDate, null);
    assert.deepEqual(body.selected, {
      from: '2026-12-01',
      to: '2026-12-27',
      totalIncome: 0,
      totalExpense: 0,
    });
    assert.equal(body.weekDivisor, 4);
    assert.deepEqual(body.threeMonths, {
      from: '2026-10-01',
      to: '2026-12-27',
      totalIncome: 0,
      totalExpense: 0,
      divisor: 1,
    });
    assert.deepEqual(body.topExpenses, []);

    await client.close();
  });

  it('firstTransactionDate ada, threeMonths divisor dibatasi 3 bulan, dan window melintasi tahun', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);
    await db.insert(schema.users).values({ firebaseUid: 'user-a', email: 'a@example.com', name: 'User A' });

    // Transaksi pertama jauh sebelum 3 bulan (harus tetap jadi firstTransactionDate)
    await db.insert(schema.transactions).values({
      id: '10000000-0000-4000-8000-000000000001',
      userId: 'user-a',
      type: 'income',
      amount: 1000,
      description: 'Lama',
      date: '2025-09-15',
      createdAt: new Date('2025-09-15T00:00:00.000Z'),
    });
    // Transaksi di window 3 bulan (Nov 2025 - Jan 2026) termasuk batas
    await db.insert(schema.transactions).values({
      id: '10000000-0000-4000-8000-000000000002',
      userId: 'user-a',
      type: 'income',
      amount: 200,
      description: 'Nov',
      date: '2025-11-01',
      createdAt: new Date('2025-11-01T00:00:00.000Z'),
    });
    await db.insert(schema.transactions).values({
      id: '10000000-0000-4000-8000-000000000003',
      userId: 'user-a',
      type: 'expense',
      amount: 50,
      description: 'Des',
      date: '2025-12-31',
      createdAt: new Date('2025-12-31T00:00:00.000Z'),
    });
    await db.insert(schema.transactions).values({
      id: '10000000-0000-4000-8000-000000000004',
      userId: 'user-a',
      type: 'income',
      amount: 300,
      description: 'Jan',
      date: '2026-01-05',
      createdAt: new Date('2026-01-05T00:00:00.000Z'),
    });
    // Setelah today (harus diabaikan)
    await db.insert(schema.transactions).values({
      id: '10000000-0000-4000-8000-000000000005',
      userId: 'user-a',
      type: 'income',
      amount: 9999,
      description: 'Masa depan',
      date: '2026-01-06',
      createdAt: new Date('2026-01-06T00:00:00.000Z'),
    });

    const res = await getStats(app, TOKEN_A, 'month=2026-01&today=2026-01-05');
    assert.equal(res.status, 200);
    const body = await asJson<StatisticsResponse>(res);
    assert.equal(body.firstTransactionDate, '2025-09-15'); // tidak dibatasi bulan terpilih
    assert.equal(body.selected.from, '2026-01-01');
    assert.equal(body.selected.to, '2026-01-05');
    assert.equal(body.selected.totalIncome, 300);
    assert.equal(body.selected.totalExpense, 0);
    assert.equal(body.weekDivisor, 1); // day 5 => ceil(5/7)=1
    assert.deepEqual(body.threeMonths, {
      from: '2025-11-01',
      to: '2026-01-05',
      totalIncome: 500, // 200 + 300, transaksi lama & masa depan tidak masuk
      totalExpense: 50,
      divisor: 3, // lebih lama dari 3 bulan => cap 3
    });

    await client.close();
  });

  it('bulan terpilih sebelum transaksi pertama -> divisor 1, totals 0, firstTransactionDate tetap ada', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);
    await db.insert(schema.users).values({ firebaseUid: 'user-a', email: 'a@example.com', name: 'User A' });
    await db.insert(schema.transactions).values({
      id: '20000000-0000-4000-8000-000000000001',
      userId: 'user-a',
      type: 'income',
      amount: 500,
      description: 'Pertama',
      date: '2026-03-10',
      createdAt: new Date('2026-03-10T00:00:00.000Z'),
    });

    const res = await getStats(app, TOKEN_A, 'month=2026-02&today=2026-03-15');
    assert.equal(res.status, 200);
    const body = await asJson<StatisticsResponse>(res);
    assert.equal(body.firstTransactionDate, '2026-03-10'); // global min <= today
    assert.equal(body.selected.to, '2026-02-28'); // bulan lalu, akhir bulan
    assert.equal(body.weekDivisor, 4);
    assert.deepEqual(body.selected, {
      from: '2026-02-01',
      to: '2026-02-28',
      totalIncome: 0,
      totalExpense: 0,
    });
    assert.equal(body.threeMonths.from, '2025-12-01'); // tetap awal bulan (terpilih-2)
    assert.equal(body.threeMonths.to, '2026-02-28');
    assert.equal(body.threeMonths.totalIncome, 0);
    assert.equal(body.threeMonths.totalExpense, 0);
    assert.equal(body.threeMonths.divisor, 1); // bulan terpilih sebelum bulan transaksi pertama

    await client.close();
  });

  it('divisor menghitung bulan transaksi pertama (1 bulan, 2 bulan) dan mengabaikan transaksi setelah today', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);
    await db.insert(schema.users).values({ firebaseUid: 'user-a', email: 'a@example.com', name: 'User A' });

    await db.insert(schema.transactions).values({
      id: '30000000-0000-4000-8000-000000000001',
      userId: 'user-a',
      type: 'income',
      amount: 100,
      description: 'Sekarang',
      date: '2026-05-02',
      createdAt: new Date('2026-05-02T00:00:00.000Z'),
    });
    // Transaksi setelah today tidak boleh jadi firstTransactionDate
    await db.insert(schema.transactions).values({
      id: '30000000-0000-4000-8000-000000000002',
      userId: 'user-a',
      type: 'expense',
      amount: 50,
      description: 'Future',
      date: '2026-05-10',
      createdAt: new Date('2026-05-10T00:00:00.000Z'),
    });

    const resMay = await asJson<StatisticsResponse>(
      await getStats(app, TOKEN_A, 'month=2026-05&today=2026-05-09'),
    );
    assert.equal(resMay.firstTransactionDate, '2026-05-02'); // bukan 2026-05-10
    assert.equal(resMay.threeMonths.divisor, 1);
    assert.equal(resMay.selected.totalIncome, 100);
    assert.equal(resMay.selected.totalExpense, 0); // expense setelah today diabaikan

    // tambah transaksi bulan sebelumnya => divisor jadi 2
    await db.insert(schema.transactions).values({
      id: '30000000-0000-4000-8000-000000000003',
      userId: 'user-a',
      type: 'expense',
      amount: 30,
      description: 'April',
      date: '2026-04-20',
      createdAt: new Date('2026-04-20T00:00:00.000Z'),
    });
    const resMay2 = await asJson<StatisticsResponse>(
      await getStats(app, TOKEN_A, 'month=2026-05&today=2026-05-09'),
    );
    assert.equal(resMay2.firstTransactionDate, '2026-04-20');
    assert.equal(resMay2.threeMonths.divisor, 2);
    assert.equal(resMay2.threeMonths.totalExpense, 30);

    await client.close();
  });

  it('topExpenses: 3 terbesar di selected, urutan stabil, abaikan income/luar range/setelah today/tabungan', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);
    await db.insert(schema.users).values({ firebaseUid: 'user-a', email: 'a@example.com', name: 'User A' });

    const rows = [
      // terpilih: top 1 (amount terbesar)
      { id: '40000000-0000-4000-8000-000000000001', type: 'expense' as const, amount: 5000, description: 'Top1', date: '2026-07-10', createdAt: new Date('2026-07-10T01:00:00.000Z') },
      // tie amount dengan Top3, date lebih baru => menang tie
      { id: '40000000-0000-4000-8000-000000000002', type: 'expense' as const, amount: 1000, description: 'Top2', date: '2026-07-12', createdAt: new Date('2026-07-12T01:00:00.000Z') },
      { id: '40000000-0000-4000-8000-000000000003', type: 'expense' as const, amount: 1000, description: 'Top3', date: '2026-07-11', createdAt: new Date('2026-07-11T01:00:00.000Z') },
      // tie amount+date, createdAt lebih baru => masuk (lebih kuat dari Top3)
      { id: '40000000-0000-4000-8000-000000000004', type: 'expense' as const, amount: 1000, description: 'Top4-created', date: '2026-07-11', createdAt: new Date('2026-07-11T02:00:00.000Z') },
      // tie amount+date+createdAt, id lebih besar => menang tie; tapi tetap urutan stabil
      { id: '40000000-0000-4000-8000-000000000005', type: 'expense' as const, amount: 500, description: 'Top4-id-b', date: '2026-07-09', createdAt: new Date('2026-07-09T01:00:00.000Z') },
      { id: '40000000-0000-4000-8000-000000000006', type: 'expense' as const, amount: 500, description: 'Top5-id-a', date: '2026-07-09', createdAt: new Date('2026-07-09T01:00:00.000Z') },
      // harus diabaikan
      { id: '40000000-0000-4000-8000-000000000007', type: 'income' as const, amount: 99999, description: 'Income', date: '2026-07-10', createdAt: new Date('2026-07-10T01:00:00.000Z') },
      { id: '40000000-0000-4000-8000-000000000008', type: 'expense' as const, amount: 99999, description: 'OutOfRange', date: '2026-06-30', createdAt: new Date('2026-06-30T01:00:00.000Z') },
      { id: '40000000-0000-4000-8000-000000000009', type: 'expense' as const, amount: 99999, description: 'AfterToday', date: '2026-07-16', createdAt: new Date('2026-07-16T01:00:00.000Z') },
    ];
    for (const row of rows) {
      await db.insert(schema.transactions).values({ ...row, userId: 'user-a' });
    }
    // tabungan tidak boleh mempengaruhi statistik
    await db.insert(schema.savingsTargets).values({
      id: '50000000-0000-4000-8000-000000000001',
      userId: 'user-a',
      name: 'Tabungan',
      targetAmount: 100000,
      createdAt: new Date('2026-07-01T00:00:00.000Z'),
    });
    await db.insert(schema.savingsEntries).values({
      id: '50000000-0000-4000-8000-000000000002',
      userId: 'user-a',
      targetId: '50000000-0000-4000-8000-000000000001',
      type: 'deposit',
      amount: 777,
      note: '',
      date: '2026-07-10',
      createdAt: new Date('2026-07-10T00:00:00.000Z'),
    });

    const res = await getStats(app, TOKEN_A, 'month=2026-07&today=2026-07-15');
    assert.equal(res.status, 200);
    const body = await asJson<StatisticsResponse>(res);
    assert.deepEqual(body.selected, {
      from: '2026-07-01',
      to: '2026-07-15',
      totalIncome: 99999,
      totalExpense: 5000 + 1000 + 1000 + 1000 + 500 + 500,
    });
    assert.deepEqual(body.topExpenses, [
      { id: '40000000-0000-4000-8000-000000000001', description: 'Top1', amount: 5000, date: '2026-07-10' },
      { id: '40000000-0000-4000-8000-000000000002', description: 'Top2', amount: 1000, date: '2026-07-12' },
      { id: '40000000-0000-4000-8000-000000000004', description: 'Top4-created', amount: 1000, date: '2026-07-11' },
    ]);

    await client.close();
  });

  it('isolasi user: statistik tidak bocor antar user', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);

    await post(app, TOKEN_A, { ...SAMPLE, type: 'income', amount: 100, date: '2026-08-01' });
    await post(app, TOKEN_B, { ...SAMPLE, type: 'income', amount: 999999, date: '2026-08-01' });
    await post(app, TOKEN_B, { ...SAMPLE, type: 'expense', amount: 888888, description: 'B', date: '2026-08-02' });

    const body = await asJson<StatisticsResponse>(
      await getStats(app, TOKEN_A, 'month=2026-08&today=2026-08-15'),
    );
    assert.equal(body.selected.totalIncome, 100);
    assert.equal(body.selected.totalExpense, 0);
    assert.equal(body.threeMonths.totalIncome, 100);
    assert.equal(body.threeMonths.totalExpense, 0);
    assert.deepEqual(body.topExpenses, []);
    assert.equal(body.firstTransactionDate, '2026-08-01');

    await client.close();
  });
});

describe('transactions - summary resolve (appliedIds)', () => {
  const today = new Date().toISOString().slice(0, 10);
  const sample = { type: 'income' as const, amount: 100000, description: 'Gaji', date: today };

  it('GET /transactions/summary lama tetap tidak berubah (tanpa appliedIds)', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);
    await post(app, TOKEN_A, { ...sample, amount: 50000 });
    const res = await app.request('/transactions/summary', { headers: headers(TOKEN_A) });
    assert.equal(res.status, 200);
    const body = await asJson<Record<string, unknown>>(res);
    assert.deepEqual(body, { totalIncome: 50000, totalExpense: 0, totalSavings: 0, balance: 50000 });
    assert.equal('appliedTransactionIds' in body, false);
    assert.equal('appliedSavingsEntryIds' in body, false);
    await client.close();
  });

  it('POST /transactions/summary: id ada, id tidak ada, id milik user lain, array kosong, angka konsisten dengan appliedIds', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);

    const idA1 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';
    const idA2 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2';
    const idB1 = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1';
    const missing = 'cccccccc-cccc-4ccc-8ccc-ccccccccccc1';

    await post(app, TOKEN_A, { ...sample, id: idA1, type: 'income', amount: 100000 });
    await post(app, TOKEN_A, { ...sample, id: idA2, type: 'expense', amount: 30000 });
    await post(app, TOKEN_B, { ...sample, id: idB1, type: 'income', amount: 777000 });

    // array kosong
    const emptyRes = await app.request('/transactions/summary', {
      method: 'POST',
      headers: { ...headers(TOKEN_A), 'content-type': 'application/json' },
      body: JSON.stringify({ transactionIds: [], savingsEntryIds: [] }),
    });
    assert.equal(emptyRes.status, 200);
    const empty = await asJson<SummaryResponse & { appliedTransactionIds: string[]; appliedSavingsEntryIds: string[] }>(emptyRes);
    assert.deepEqual(empty.totalIncome, 100000);
    assert.deepEqual(empty.totalExpense, 30000);
    assert.deepEqual(empty.totalSavings, 0);
    assert.deepEqual(empty.balance, 70000);
    assert.deepEqual(empty.appliedTransactionIds, []);
    assert.deepEqual(empty.appliedSavingsEntryIds, []);

    // mix: ada (milik sendiri), tidak ada, milik user lain
    const res = await app.request('/transactions/summary', {
      method: 'POST',
      headers: { ...headers(TOKEN_A), 'content-type': 'application/json' },
      body: JSON.stringify({ transactionIds: [idA1, missing, idB1, idA2], savingsEntryIds: [missing] }),
    });
    assert.equal(res.status, 200);
    const body = await asJson<SummaryResponse & { appliedTransactionIds: string[]; appliedSavingsEntryIds: string[] }>(res);
    // angka adalah total DB aktual user A (sudah include idA1/idA2); idB1 milik user lain tidak bocor
    assert.deepEqual(body.totalIncome, 100000);
    assert.deepEqual(body.totalExpense, 30000);
    assert.deepEqual(body.totalSavings, 0);
    assert.deepEqual(body.balance, 70000);
    // appliedIds hanya milik uid login yang memang ada
    assert.deepEqual(body.appliedTransactionIds, [idA1, idA2].sort());
    assert.deepEqual(body.appliedSavingsEntryIds, []);
    // konsistensi: angka = nilai yang sama dengan GET summary (sumber yang sama)
    const getRes = await asJson<SummaryResponse>(await app.request('/transactions/summary', { headers: headers(TOKEN_A) }));
    assert.deepEqual(
      { totalIncome: body.totalIncome, totalExpense: body.totalExpense, totalSavings: body.totalSavings, balance: body.balance },
      getRes,
    );

    await client.close();
  });

  it('POST /transactions/summary: lebih dari 500 id -> 400', async () => {
    const { db, client } = await createTestDb();
    const app = createTestApp(db);
        const tooMany = Array.from({ length: 501 }, (_, i) => `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`);
    const res = await app.request('/transactions/summary', {
      method: 'POST',
      headers: { ...headers(TOKEN_A), 'content-type': 'application/json' },
      body: JSON.stringify({ transactionIds: tooMany, savingsEntryIds: [] }),
    });
    assert.equal(res.status, 400);
    const res2 = await app.request('/transactions/summary', {
      method: 'POST',
      headers: { ...headers(TOKEN_A), 'content-type': 'application/json' },
      body: JSON.stringify({ transactionIds: [], savingsEntryIds: tooMany }),
    });
    assert.equal(res2.status, 400);
    await client.close();
  });
});

