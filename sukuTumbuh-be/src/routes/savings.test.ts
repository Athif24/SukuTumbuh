import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { describe, it } from 'node:test';
import { fileURLToPath } from 'node:url';

import { PGlite } from '@electric-sql/pglite';
import { drizzle } from 'drizzle-orm/pglite';

import * as schema from '../db/schema.js';
import type { SavingsBatchRunner, SavingsStatement } from '../db/runner.js';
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

type TestDb = { client: PGlite; db: AppDb; runner: SavingsBatchRunner };
type TargetDto = {
  id: string;
  name: string;
  targetAmount: number;
  savedAmount: number;
  createdAt: string;
};
type EntryDto = {
  id: string;
  targetId: string;
  type: 'deposit' | 'withdraw';
  amount: number;
  note: string;
  date: string;
  createdAt: string;
};
type TargetsResponse = { items: TargetDto[] };
type EntriesResponse = { items: EntryDto[]; nextCursor: string | null };
type SummaryResponse = {
  totalIncome: number;
  totalExpense: number;
  totalSavings: number;
  balance: number;
};

async function asJson<T>(res: Response): Promise<T> {
  return (await res.json()) as T;
}

function createPgliteRunner(client: PGlite): SavingsBatchRunner {
  return {
    async batch(statements: readonly SavingsStatement[]) {
      const results: unknown[][] = [];
      await client.transaction(async (tx) => {
        for (const statement of statements) {
          const result = await tx.query(statement.sql, statement.params as unknown[]);
          results.push(result.rows);
        }
      });
      return results;
    },
  };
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

  const db = drizzle(client, { schema }) as unknown as AppDb;
  return { client, db, runner: createPgliteRunner(client) };
}

function createTestApp(
  db: AppDb,
  runner: SavingsBatchRunner,
  onGetDb?: () => Promise<void>,
) {
  let calls = 0;
  return createApp({
    verifyToken: async (token) => {
      const claims = CLAIMS[token];
      if (!claims) throw new AuthError();
      return claims;
    },
    getDb: async () => {
      if (onGetDb) {
        calls++;
        if (calls === 2) await onGetDb();
      }
      return db;
    },
    getSavingsBatchRunner: async () => runner,
  });
}

function headers(token?: string) {
  return {
    ...(token ? { Authorization: `Bearer ${token}` } : {}),
    'Content-Type': 'application/json',
  };
}

const TARGET = { name: 'Liburan', targetAmount: 1_000_000 };
const ID_TARGET = '11111111-1111-4111-8111-111111111111';
const ID_ENTRY = '22222222-2222-4222-8222-222222222222';
const DATE = '2026-12-25';

type App = ReturnType<typeof createApp>;

function getTargets(app: App, token?: string) {
  return app.request('/savings/targets', { headers: headers(token) });
}
function postTarget(app: App, token: string | undefined, body: unknown) {
  return app.request('/savings/targets', {
    method: 'POST',
    headers: headers(token),
    body: JSON.stringify(body),
  });
}
function patchTarget(app: App, token: string | undefined, id: string, body: unknown) {
  return app.request(`/savings/targets/${id}`, {
    method: 'PATCH',
    headers: headers(token),
    body: JSON.stringify(body),
  });
}
function deleteTarget(app: App, token: string | undefined, id: string) {
  return app.request(`/savings/targets/${id}`, { method: 'DELETE', headers: headers(token) });
}
function getEntries(app: App, token: string | undefined, targetId: string, query = '') {
  return app.request(`/savings/targets/${targetId}/entries${query}`, {
    headers: headers(token),
  });
}
function postEntry(app: App, token: string | undefined, targetId: string, body: unknown) {
  return app.request(`/savings/targets/${targetId}/entries`, {
    method: 'POST',
    headers: headers(token),
    body: JSON.stringify(body),
  });
}
function deleteEntry(app: App, token: string | undefined, id: string) {
  return app.request(`/savings/entries/${id}`, { method: 'DELETE', headers: headers(token) });
}
function getSummary(app: App, token: string) {
  return app.request('/transactions/summary', { headers: headers(token) });
}
function postTransaction(app: App, token: string, body: unknown) {
  return app.request('/transactions', {
    method: 'POST',
    headers: headers(token),
    body: JSON.stringify(body),
  });
}

async function createTargetAndDeposit(
  app: App,
  token = TOKEN_A,
  amount = 500_000,
): Promise<{ target: TargetDto; deposit: EntryDto }> {
  const target = await asJson<TargetDto>(await postTarget(app, token, TARGET));
  const deposit = await asJson<EntryDto>(
    await postEntry(app, token, target.id, {
      type: 'deposit',
      amount,
      date: DATE,
    }),
  );
  return { target, deposit };
}

describe('savings â€” auth (401)', () => {
  it('semua endpoint menolak tanpa / dengan token invalid', async () => {
    const { client, db, runner } = await createTestDb();
    const app = createTestApp(db, runner);
    const id = ID_TARGET;

    const responses = [
      await getTargets(app),
      await postTarget(app, undefined, TARGET),
      await patchTarget(app, undefined, id, { name: 'Baru' }),
      await deleteTarget(app, undefined, id),
      await getEntries(app, undefined, id),
      await postEntry(app, undefined, id, { type: 'deposit', amount: 1000, date: DATE }),
      await deleteEntry(app, undefined, ID_ENTRY),
      await getTargets(app, 'invalid'),
      await postEntry(app, 'invalid', id, { type: 'deposit', amount: 1000, date: DATE }),
    ];

    for (const res of responses) {
      assert.equal(res.status, 401);
      assert.deepEqual(await res.json(), { error: 'Unauthorized' });
    }
    await client.close();
  });
});

describe('savings â€” validasi (400)', () => {
  it('POST target/entry menolak body tidak valid', async () => {
    const { client, db, runner } = await createTestDb();
    const app = createTestApp(db, runner);
    const target = await asJson<TargetDto>(await postTarget(app, TOKEN_A, TARGET));

    const badJson = await app.request('/savings/targets', {
      method: 'POST',
      headers: headers(TOKEN_A),
      body: '{',
    });
    assert.equal(badJson.status, 400);

    const badTargets = [
      { ...TARGET, id: 'bukan-uuid' },
      { ...TARGET, name: '   ' },
      { ...TARGET, name: 'a'.repeat(51) },
      { ...TARGET, targetAmount: 0 },
      { ...TARGET, targetAmount: -1 },
      { ...TARGET, targetAmount: 1.5 },
      { ...TARGET, targetAmount: 1_000_000_000_001 },
      { ...TARGET, extra: true },
    ];
    for (const body of badTargets) {
      assert.equal((await postTarget(app, TOKEN_A, body)).status, 400, JSON.stringify(body));
    }

    const badEntries = [
      { id: 'bukan-uuid', type: 'deposit', amount: 1000, date: DATE },
      { type: 'transfer', amount: 1000, date: DATE },
      { type: 'deposit', amount: 0, date: DATE },
      { type: 'deposit', amount: 1_000_000_000_001, date: DATE },
      { type: 'deposit', amount: 1000, date: '2026-02-30' },
      { type: 'deposit', amount: 1000, date: '1899-12-31' },
      { type: 'deposit', amount: 1000, date: '2101-01-01' },
      { type: 'deposit', amount: 1000, date: DATE, note: 'a'.repeat(101) },
      { type: 'deposit', amount: 1000, date: DATE, extra: true },
    ];
    for (const body of badEntries) {
      assert.equal((await postEntry(app, TOKEN_A, target.id, body)).status, 400, JSON.stringify(body));
    }
    await client.close();
  });

  it('PATCH/DELETE id tidak valid, PATCH kosong, query invalid', async () => {
    const { client, db, runner } = await createTestDb();
    const app = createTestApp(db, runner);

    assert.equal((await patchTarget(app, TOKEN_A, 'bukan-uuid', { name: 'A' })).status, 400);
    assert.equal((await deleteTarget(app, TOKEN_A, 'bukan-uuid')).status, 400);
    assert.equal((await deleteEntry(app, TOKEN_A, 'bukan-uuid')).status, 400);
    assert.equal((await getEntries(app, TOKEN_A, 'bukan-uuid')).status, 400);
    assert.equal((await postEntry(app, TOKEN_A, 'bukan-uuid', { type: 'deposit', amount: 1, date: DATE })).status, 400);
    assert.equal((await patchTarget(app, TOKEN_A, ID_TARGET, {})).status, 400);
    assert.equal((await patchTarget(app, TOKEN_A, ID_TARGET, { unknown: 1 })).status, 400);

    const target = await asJson<TargetDto>(await postTarget(app, TOKEN_A, TARGET));
    const badQueries = [
      '?limit=0',
      '?limit=101',
      '?limit=abc',
      '?cursor=not-base64-json',
      `?cursor=${encodeURIComponent(encodeCursor({ date: '2026-02-30', createdAt: '2026-12-25T10:00:00.000Z', id: ID_ENTRY }))}`,
    ];
    for (const query of badQueries) {
      assert.equal((await getEntries(app, TOKEN_A, target.id, query)).status, 400, query);
    }
    await client.close();
  });
});

describe('savings â€” CRUD, savedAmount & summary', () => {
  it('POST/GET/PATCH/DELETE target, entri, dan summary terintegrasi', async () => {
    const { client, db, runner } = await createTestDb();
    const app = createTestApp(db, runner);

    assert.deepEqual(await asJson<TargetsResponse>(await getTargets(app, TOKEN_A)), { items: [] });
    assert.equal((await postTransaction(app, TOKEN_A, {
      type: 'income', amount: 2_000_000, description: 'Gaji', date: DATE,
    })).status, 201);
    assert.equal((await postTransaction(app, TOKEN_A, {
      type: 'expense', amount: 200_000, description: 'Makan', date: DATE,
    })).status, 201);

    const created = await asJson<TargetDto>(await postTarget(app, TOKEN_A, TARGET));
    assert.equal(created.name, 'Liburan');
    assert.equal(created.targetAmount, 1_000_000);
    assert.equal(created.savedAmount, 0);
    assert.match(created.id, /^[0-9a-f-]{36}$/);

    const deposit = await asJson<EntryDto>(
      await postEntry(app, TOKEN_A, created.id, { type: 'deposit', amount: 600_000, date: DATE }),
    );
    assert.equal(deposit.type, 'deposit');
    assert.equal(deposit.amount, 600_000);
    assert.equal(deposit.note, '');
    assert.match(deposit.createdAt, /^\d{4}-\d{2}-\d{2}T/);

    const withdraw = await asJson<EntryDto>(
      await postEntry(app, TOKEN_A, created.id, {
        type: 'withdraw', amount: 100_000, note: '  Belanja  ', date: DATE,
      }),
    );
    assert.equal(withdraw.note, 'Belanja');

    const targets = await asJson<TargetsResponse>(await getTargets(app, TOKEN_A));
    assert.equal(targets.items.length, 1);
    assert.equal(targets.items[0].savedAmount, 500_000);

    const entries = await asJson<EntriesResponse>(await getEntries(app, TOKEN_A, created.id));
    assert.equal(entries.items.length, 2);
    assert.equal(entries.nextCursor, null);
    assert.deepEqual(entries.items.map((e) => e.id).sort(), [deposit.id, withdraw.id].sort());

    assert.deepEqual(await asJson<SummaryResponse>(await getSummary(app, TOKEN_A)), {
      totalIncome: 2_000_000,
      totalExpense: 200_000,
      totalSavings: 500_000,
      balance: 1_300_000,
    });

    const patched = await asJson<TargetDto>(
      await patchTarget(app, TOKEN_A, created.id, { name: '  Dana Darurat  ', targetAmount: 2_000_000 }),
    );
    assert.equal(patched.name, 'Dana Darurat');
    assert.equal(patched.targetAmount, 2_000_000);
    assert.equal(patched.savedAmount, 500_000);

    assert.equal((await deleteTarget(app, TOKEN_A, created.id)).status, 204);
    assert.deepEqual(await asJson<TargetsResponse>(await getTargets(app, TOKEN_A)), { items: [] });
    assert.equal((await getEntries(app, TOKEN_A, created.id)).status, 404);
    assert.equal((await deleteEntry(app, TOKEN_A, deposit.id)).status, 404);
    assert.deepEqual(await asJson<SummaryResponse>(await getSummary(app, TOKEN_A)), {
      totalIncome: 2_000_000,
      totalExpense: 200_000,
      totalSavings: 0,
      balance: 1_800_000,
    });

    await client.close();
  });
});

describe('savings â€” isolasi antar user', () => {
  it('user lain tidak bisa melihat/mengubah/menghapus target & entri', async () => {
    const { client, db, runner } = await createTestDb();
    const app = createTestApp(db, runner);
    const { target, deposit } = await createTargetAndDeposit(app, TOKEN_A, 400_000);
    const targetB = await asJson<TargetDto>(await postTarget(app, TOKEN_B, TARGET));

    assert.deepEqual((await asJson<TargetsResponse>(await getTargets(app, TOKEN_B))).items.map((t) => t.id), [targetB.id]);
    assert.equal((await patchTarget(app, TOKEN_B, target.id, { name: 'Hack' })).status, 404);
    assert.equal((await deleteTarget(app, TOKEN_B, target.id)).status, 404);
    assert.equal((await getEntries(app, TOKEN_B, target.id)).status, 404);
    assert.equal((await postEntry(app, TOKEN_B, target.id, { type: 'deposit', amount: 1, date: DATE })).status, 404);
    assert.equal((await deleteEntry(app, TOKEN_B, deposit.id)).status, 404);

    assert.deepEqual(await asJson<SummaryResponse>(await getSummary(app, TOKEN_B)), {
      totalIncome: 0, totalExpense: 0, totalSavings: 0, balance: 0,
    });
    assert.equal((await asJson<TargetsResponse>(await getTargets(app, TOKEN_A))).items[0].savedAmount, 400_000);
    await client.close();
  });

  it('DELETE /me menghapus target & entri user tersebut saja', async () => {
    const { client, db, runner } = await createTestDb();
    const app = createTestApp(db, runner);
    const { target, deposit } = await createTargetAndDeposit(app, TOKEN_A, 300_000);
    await createTargetAndDeposit(app, TOKEN_B, 700_000);

    assert.equal((await app.request('/me', { method: 'DELETE', headers: headers(TOKEN_A) })).status, 204);
    assert.deepEqual(await asJson<TargetsResponse>(await getTargets(app, TOKEN_A)), { items: [] });
    assert.equal((await getEntries(app, TOKEN_A, target.id)).status, 404);
    assert.equal((await deleteEntry(app, TOKEN_A, deposit.id)).status, 404);

    const itemsB = (await asJson<TargetsResponse>(await getTargets(app, TOKEN_B))).items;
    assert.equal(itemsB.length, 1);
    assert.equal(itemsB[0].savedAmount, 700_000);
    await client.close();
  });
});

describe('savings â€” idempotensi POST (id UUID dari client)', () => {
  it('target: 201 baru, 200 replay (body diabaikan), 409 ID_CONFLICT milik user lain', async () => {
    const { client, db, runner } = await createTestDb();
    const app = createTestApp(db, runner);

    const first = await postTarget(app, TOKEN_A, { ...TARGET, id: ID_TARGET });
    assert.equal(first.status, 201);
    const original = await asJson<TargetDto>(first);
    assert.equal(original.id, ID_TARGET);

    const replay = await postTarget(app, TOKEN_A, {
      id: ID_TARGET, name: 'Diubah', targetAmount: 999,
    });
    assert.equal(replay.status, 200);
    assert.deepEqual(await asJson<TargetDto>(replay), original);

    const conflict = await postTarget(app, TOKEN_B, { ...TARGET, id: ID_TARGET });
    assert.equal(conflict.status, 409);
    assert.deepEqual(await asJson<Record<string, unknown>>(conflict), {
      error: 'Conflict', code: 'ID_CONFLICT',
    });
    assert.equal((await asJson<TargetsResponse>(await getTargets(app, TOKEN_B))).items.length, 0);
    await client.close();
  });

  it('entry: replay 200 walau saldo sudah berubah; id milik user lain 409 ID_CONFLICT', async () => {
    const { client, db, runner } = await createTestDb();
    const app = createTestApp(db, runner);
    const target = await asJson<TargetDto>(await postTarget(app, TOKEN_A, TARGET));

    const deposit = await postEntry(app, TOKEN_A, target.id, {
      id: ID_ENTRY, type: 'deposit', amount: 300_000, date: DATE,
    });
    assert.equal(deposit.status, 201);
    const original = await asJson<EntryDto>(deposit);
    assert.equal(original.id, ID_ENTRY);

    const replayDeposit = await postEntry(app, TOKEN_A, target.id, {
      id: ID_ENTRY, type: 'withdraw', amount: 999_999, note: 'Diabaikan', date: '2026-12-26',
    });
    assert.equal(replayDeposit.status, 200);
    assert.deepEqual(await asJson<EntryDto>(replayDeposit), original);

    // Tarik penuh (saldo jadi 0), lalu replay ID penarikan pertama harus tetap 200.
    const withdrawId = '33333333-3333-4333-8333-333333333333';
    const withdraw = await postEntry(app, TOKEN_A, target.id, {
      id: withdrawId, type: 'withdraw', amount: 300_000, date: DATE,
    });
    assert.equal(withdraw.status, 201);
    const replayWithdraw = await postEntry(app, TOKEN_A, target.id, {
      id: withdrawId, type: 'withdraw', amount: 300_000, date: DATE,
    });
    assert.equal(replayWithdraw.status, 200);
    assert.deepEqual(await asJson<EntryDto>(replayWithdraw), await asJson<EntryDto>(withdraw));

    const conflict = await postEntry(app, TOKEN_B, target.id, {
      id: ID_ENTRY, type: 'deposit', amount: 1000, date: DATE,
    });
    assert.equal(conflict.status, 409);
    assert.deepEqual(await asJson<Record<string, unknown>>(conflict), {
      error: 'Conflict', code: 'ID_CONFLICT',
    });
    assert.equal((await asJson<TargetsResponse>(await getTargets(app, TOKEN_A))).items[0].savedAmount, 0);
    await client.close();
  });

  it(' tanpa id -> 201 UUID otomatis', async () => {
    const { client, db, runner } = await createTestDb();
    const app = createTestApp(db, runner);
    const target = await asJson<TargetDto>(await postTarget(app, TOKEN_A, TARGET));
    const res = await postEntry(app, TOKEN_A, target.id, { type: 'deposit', amount: 1000, date: DATE });
    assert.equal(res.status, 201);
    assert.match((await asJson<EntryDto>(res)).id, /^[0-9a-f-]{36}$/);
    await client.close();
  });

  it('request bersamaan id sama -> tepat satu baris, 201 + 200', async () => {
    const { client, db, runner } = await createTestDb();
    let release!: () => void;
    const gate = new Promise<void>((resolve) => { release = resolve; });
    const app = createTestApp(db, runner, async () => { release(); });

    const [first, second] = await Promise.all([
      postTarget(app, TOKEN_A, { ...TARGET, id: ID_TARGET }),
      postTarget(app, TOKEN_A, { ...TARGET, id: ID_TARGET, name: 'Duplikat' }),
    ]);
    await gate;
    assert.deepEqual([first.status, second.status].sort(), [200, 201]);
    assert.equal((await asJson<TargetsResponse>(await getTargets(app, TOKEN_A))).items.length, 1);

    const targetId = ID_TARGET;
    const [e1, e2] = await Promise.all([
      postEntry(app, TOKEN_A, targetId, { id: ID_ENTRY, type: 'deposit', amount: 50_000, date: DATE }),
      postEntry(app, TOKEN_A, targetId, { id: ID_ENTRY, type: 'deposit', amount: 99_000, date: DATE }),
    ]);
    assert.deepEqual([e1.status, e2.status].sort(), [200, 201]);
    assert.deepEqual(await asJson<EntryDto>(e1), await asJson<EntryDto>(e2));
    assert.equal((await asJson<EntriesResponse>(await getEntries(app, TOKEN_A, targetId))).items.length, 1);
    await client.close();
  });
});

describe('savings â€” guard savedAmount & konkurensi', () => {
  it('tarik melebihi savedAmount -> 409 INSUFFICIENT_SAVINGS; setoran boleh lewat target', async () => {
    const { client, db, runner } = await createTestDb();
    const app = createTestApp(db, runner);
    const target = await asJson<TargetDto>(await postTarget(app, TOKEN_A, { name: 'Kecil', targetAmount: 100_000 }));

    const over = await postEntry(app, TOKEN_A, target.id, { type: 'deposit', amount: 500_000, date: DATE });
    assert.equal(over.status, 201);

    const tooMuch = await postEntry(app, TOKEN_A, target.id, { type: 'withdraw', amount: 500_001, date: DATE });
    assert.equal(tooMuch.status, 409);
    assert.deepEqual(await asJson<Record<string, unknown>>(tooMuch), {
      error: 'Insufficient savings balance', code: 'INSUFFICIENT_SAVINGS',
    });

    const exact = await postEntry(app, TOKEN_A, target.id, { type: 'withdraw', amount: 500_000, date: DATE });
    assert.equal(exact.status, 201);
    assert.equal((await asJson<TargetsResponse>(await getTargets(app, TOKEN_A))).items[0].savedAmount, 0);
    await client.close();
  });

  it('hapus setoran yang membuat savedAmount negatif -> 409; hapus withdraw & setoran aman -> 204', async () => {
    const { client, db, runner } = await createTestDb();
    const app = createTestApp(db, runner);
    const { target, deposit } = await createTargetAndDeposit(app, TOKEN_A, 100_000);
    const withdraw = await asJson<EntryDto>(
      await postEntry(app, TOKEN_A, target.id, { type: 'withdraw', amount: 80_000, date: DATE }),
    );

    const badDelete = await deleteEntry(app, TOKEN_A, deposit.id);
    assert.equal(badDelete.status, 409);
    assert.deepEqual(await asJson<Record<string, unknown>>(badDelete), {
      error: 'Insufficient savings balance', code: 'INSUFFICIENT_SAVINGS',
    });
    assert.equal((await asJson<TargetsResponse>(await getTargets(app, TOKEN_A))).items[0].savedAmount, 20_000);

    assert.equal((await deleteEntry(app, TOKEN_A, withdraw.id)).status, 204);
    assert.equal((await deleteEntry(app, TOKEN_A, deposit.id)).status, 204);
    assert.equal((await asJson<TargetsResponse>(await getTargets(app, TOKEN_A))).items[0].savedAmount, 0);
    await client.close();
  });

  it('runner memakai SELECT ... FOR UPDATE lalu statement bersyarat (READ COMMITTED, tanpa retry 40001)', async () => {
    const { client, db, runner } = await createTestDb();
    const statementsLog: SavingsStatement[][] = [];
    const spyRunner: SavingsBatchRunner = {
      async batch(statements) {
        statementsLog.push([...statements]);
        return runner.batch(statements);
      },
    };
    const app = createTestApp(db, spyRunner);
    const { target } = await createTargetAndDeposit(app, TOKEN_A, 200_000);

    const withdraw = await asJson<EntryDto>(
      await postEntry(app, TOKEN_A, target.id, { type: 'withdraw', amount: 50_000, date: DATE }),
    );
    assert.equal((await deleteEntry(app, TOKEN_A, withdraw.id)).status, 204);
    assert.equal(statementsLog.length, 3);
    for (const statements of statementsLog) {
      assert.equal(statements.length, 2);
      assert.match(statements[0].sql, /SELECT id FROM savings_targets WHERE id = \$1 AND user_id = \$2 FOR UPDATE/);
      assert.deepEqual(statements[0].params, [target.id, 'user-a']);
      assert.match(statements[1].sql, /sum\(case when type = 'deposit'/);
    }
    assert.match(statementsLog[0][1].sql, /ON CONFLICT \(id\) DO NOTHING/);
    assert.match(statementsLog[1][1].sql, /ON CONFLICT \(id\) DO NOTHING/);
    assert.match(statementsLog[2][1].sql, /DELETE FROM savings_entries/);
    await client.close();
  });

  it('dua penarikan bersamaan: tepat satu lolos, savedAmount tidak negatif', async () => {
    const { client, db, runner } = await createTestDb();
    let release!: () => void;
    const gate = new Promise<void>((resolve) => { release = resolve; });
    const app = createTestApp(db, runner, async () => { release(); });
    const { target } = await createTargetAndDeposit(app, TOKEN_A, 300_000);

    const [first, second] = await Promise.all([
      postEntry(app, TOKEN_A, target.id, { type: 'withdraw', amount: 300_000, date: DATE }),
      postEntry(app, TOKEN_A, target.id, { type: 'withdraw', amount: 300_000, date: DATE }),
    ]);
    await gate;
    assert.deepEqual([first.status, second.status].sort(), [201, 409]);
    const loser = first.status === 409 ? first : second;
    assert.deepEqual(await asJson<Record<string, unknown>>(loser), {
      error: 'Insufficient savings balance', code: 'INSUFFICIENT_SAVINGS',
    });
    assert.equal((await asJson<TargetsResponse>(await getTargets(app, TOKEN_A))).items[0].savedAmount, 0);
    assert.equal((await asJson<EntriesResponse>(await getEntries(app, TOKEN_A, target.id))).items.length, 2);

    const negative = await client.query<{ saved: string }>(
      'SELECT coalesce(sum(case when type = \'deposit\' then amount else -amount end), 0) AS saved FROM savings_entries',
    );
    assert.equal(Number(negative.rows[0].saved), 0);
    await client.close();
  });

  it('dua DELETE deposit bersamaan: hanya satu yang lolos bila saldo tidak cukup', async () => {
    const { client, db, runner } = await createTestDb();
    let release!: () => void;
    const gate = new Promise<void>((resolve) => { release = resolve; });
    const app = createTestApp(db, runner, async () => { release(); });
    const { target, deposit } = await createTargetAndDeposit(app, TOKEN_A, 200_000);
    const secondDeposit = await asJson<EntryDto>(
      await postEntry(app, TOKEN_A, target.id, { type: 'deposit', amount: 200_000, date: DATE }),
    );
    await postEntry(app, TOKEN_A, target.id, { type: 'withdraw', amount: 100_000, date: DATE });

    const [first, second] = await Promise.all([
      deleteEntry(app, TOKEN_A, deposit.id),
      deleteEntry(app, TOKEN_A, secondDeposit.id),
    ]);
    await gate;
    assert.deepEqual([first.status, second.status].sort(), [204, 409]);
    const loser = first.status === 409 ? first : second;
    assert.equal((await asJson<Record<string, unknown>>(loser)).code, 'INSUFFICIENT_SAVINGS');
    assert.equal((await asJson<TargetsResponse>(await getTargets(app, TOKEN_A))).items[0].savedAmount, 100_000);
    await client.close();
  });

  it('dua DELETE entry yang sama bersamaan: satu 204, satu 404', async () => {
    const { client, db, runner } = await createTestDb();
    let release!: () => void;
    const gate = new Promise<void>((resolve) => { release = resolve; });
    const app = createTestApp(db, runner, async () => { release(); });
    const { target, deposit } = await createTargetAndDeposit(app, TOKEN_A, 100_000);

    const [first, second] = await Promise.all([
      deleteEntry(app, TOKEN_A, deposit.id),
      deleteEntry(app, TOKEN_A, deposit.id),
    ]);
    await gate;
    assert.deepEqual([first.status, second.status].sort(), [204, 404]);
    const loser = first.status === 404 ? first : second;
    assert.deepEqual(await asJson<Record<string, unknown>>(loser), { error: 'Entry not found' });
    assert.deepEqual(await asJson<EntriesResponse>(await getEntries(app, TOKEN_A, target.id)), {
      items: [], nextCursor: null,
    });
    await client.close();
  });

  it('INSERT_ENTRY_SQL mengembalikan date::text AS date dan DTO memakai string itu apa adanya', async () => {
    const { client, db, runner } = await createTestDb();
    const statementsLog: SavingsStatement[][] = [];
    const spyRunner: SavingsBatchRunner = {
      async batch(statements) {
        statementsLog.push([...statements]);
        return runner.batch(statements);
      },
    };
    const app = createTestApp(db, spyRunner);
    const target = await asJson<TargetDto>(await postTarget(app, TOKEN_A, TARGET));

    for (const date of ['2026-01-01', '2026-02-28', '2026-12-25']) {
      const res = await postEntry(app, TOKEN_A, target.id, { type: 'deposit', amount: 1000, date });
      assert.equal(res.status, 201);
      assert.equal((await asJson<EntryDto>(res)).date, date);
    }
    assert.match(statementsLog[0][1].sql, /date::text AS date/);

    // Pastikan RETURNING benar-benar menghasilkan string tanggal, bukan object Date.
    const [raw] = await runner.batch([{
      sql: 'SELECT date::text AS date FROM savings_entries ORDER BY date ASC LIMIT 1',
      params: [],
    }]);
    const row = raw[0] as { date: unknown };
    assert.equal(typeof row.date, 'string');
    assert.equal(row.date, '2026-01-01');
    await client.close();
  });
});

describe('savings â€” paginasi cursor', () => {
  it('urut date DESC, created_at DESC, id DESC tanpa duplikat/lewat', async () => {
    const { client, db, runner } = await createTestDb();
    const app = createTestApp(db, runner);
    const target = await asJson<TargetDto>(await postTarget(app, TOKEN_A, TARGET));
    await db.insert(schema.users).values({
      firebaseUid: 'user-a', email: 'a@example.com', name: 'User A',
    }).onConflictDoNothing();

    const sameTime = new Date('2026-12-25T10:00:00.000Z');
    const rows = [
      { id: '00000000-0000-4000-8000-000000000001', date: '2026-12-20', createdAt: sameTime },
      { id: '00000000-0000-4000-8000-000000000002', date: '2026-12-25', createdAt: sameTime },
      { id: '00000000-0000-4000-8000-000000000003', date: '2026-12-25', createdAt: sameTime },
      { id: '00000000-0000-4000-8000-000000000004', date: '2026-12-25', createdAt: new Date('2026-12-25T09:00:00.000Z') },
      { id: '00000000-0000-4000-8000-000000000005', date: '2026-12-26', createdAt: sameTime },
    ];
    for (const row of rows) {
      await db.insert(schema.savingsEntries).values({
        ...row, userId: 'user-a', targetId: target.id,
        type: 'deposit', amount: 10, note: '',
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
      const url: string = `/savings/targets/${target.id}/entries?limit=2${cursor ? `&cursor=${encodeURIComponent(cursor)}` : ''}`;
      const page: EntriesResponse = await asJson<EntriesResponse>(
        await app.request(url, { headers: headers(TOKEN_A) }),
      );
      assert.ok(page.items.length <= 2);
      collected.push(...page.items.map((item) => item.id));
      cursor = page.nextCursor;
    } while (cursor);
    assert.deepEqual(collected, expected);
    await client.close();
  });
});

describe('savings - targets resolve (appliedIds)', () => {
  const today = new Date().toISOString().slice(0, 10);

  it('GET /savings/targets lama tetap tidak berubah (tanpa appliedEntryIds)', async () => {
    const { db, client, runner } = await createTestDb();
    const app = createTestApp(db, runner);
    const t = await postTarget(app, TOKEN_A, { name: 'A', targetAmount: 1000 });
    const target = await asJson<TargetDto>(t);
    await postEntry(app, TOKEN_A, target.id, { type: 'deposit', amount: 200, note: 'x', date: today });
    const res = await app.request('/savings/targets', { headers: headers(TOKEN_A) });
    assert.equal(res.status, 200);
    const body = await asJson<{ items: Array<Record<string, unknown>> }>(res);
    assert.equal(body.items.length, 1);
    assert.equal('appliedEntryIds' in body, false);
    assert.deepEqual(body.items[0].savedAmount, 200);
    await client.close();
  });

  it('POST /savings/targets/resolve: id ada, tidak ada, milik user lain, array kosong, angka konsisten dengan appliedIds', async () => {
    const { db, client, runner } = await createTestDb();
    const app = createTestApp(db, runner);

    const targetA = await asJson<TargetDto>(await postTarget(app, TOKEN_A, { name: 'A', targetAmount: 100000 }));
    const targetB = await asJson<TargetDto>(await postTarget(app, TOKEN_B, { name: 'B', targetAmount: 100000 }));

    const entryA1 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1';
    const entryA2 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa2';
    const entryB1 = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb1';
    const missing = 'cccccccc-cccc-4ccc-8ccc-ccccccccccc1';

    await postEntry(app, TOKEN_A, targetA.id, { id: entryA1, type: 'deposit', amount: 50000, note: '', date: today });
    await postEntry(app, TOKEN_A, targetA.id, { id: entryA2, type: 'withdraw', amount: 10000, note: '', date: today });
    await postEntry(app, TOKEN_B, targetB.id, { id: entryB1, type: 'deposit', amount: 99999, note: '', date: today });

    // array kosong
    const emptyRes = await app.request('/savings/targets/resolve', {
      method: 'POST',
      headers: { ...headers(TOKEN_A), 'content-type': 'application/json' },
      body: JSON.stringify({ entryIds: [] }),
    });
    assert.equal(emptyRes.status, 200);
    const empty = await asJson<{ items: TargetDto[]; appliedEntryIds: string[] }>(emptyRes);
    assert.deepEqual(empty.appliedEntryIds, []);
    assert.equal(empty.items[0].savedAmount, 40000);

    // mix ids
    const res = await app.request('/savings/targets/resolve', {
      method: 'POST',
      headers: { ...headers(TOKEN_A), 'content-type': 'application/json' },
      body: JSON.stringify({ entryIds: [entryA1, missing, entryB1, entryA2] }),
    });
    assert.equal(res.status, 200);
    const body = await asJson<{ items: TargetDto[]; appliedEntryIds: string[] }>(res);
    // angka target konsisten (savedAmount aktual DB user A)
    assert.equal(body.items.length, 1);
    assert.equal(body.items[0].id, targetA.id);
    assert.equal(body.items[0].savedAmount, 40000);
    // applied hanya milik uid login yang ada
    assert.deepEqual(body.appliedEntryIds, [entryA1, entryA2].sort());
    // konsistensi dengan GET lama
    const getRes = await asJson<TargetsResponse>(await app.request('/savings/targets', { headers: headers(TOKEN_A) }));
    assert.deepEqual(body.items, getRes.items);

    await client.close();
  });

  it('POST /savings/targets/resolve: lebih dari 500 id -> 400', async () => {
    const { db, client, runner } = await createTestDb();
    const app = createTestApp(db, runner);
        const tooMany = Array.from({ length: 501 }, (_, i) => `00000000-0000-4000-8000-${String(i).padStart(12, '0')}`);
    const res = await app.request('/savings/targets/resolve', {
      method: 'POST',
      headers: { ...headers(TOKEN_A), 'content-type': 'application/json' },
      body: JSON.stringify({ entryIds: tooMany }),
    });
    assert.equal(res.status, 400);
    await client.close();
  });
});

