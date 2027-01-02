import { randomUUID } from 'node:crypto';

import { and, desc, eq, lt, or, sql } from 'drizzle-orm';
import { HTTPException } from 'hono/http-exception';

import type { SavingsBatchRunner } from '../db/runner.js';
import { savingsEntries, savingsTargets } from '../db/schema.js';
import { ERROR_CODES, ApiError } from '../middleware/error-handler.js';
import type { AppDb, VerifiedFirebaseToken } from '../middleware/auth.js';
import { ensureUser } from './transactions.js';
import {
  decodeCursor,
  encodeCursor,
  type SavingsCursor,
  type SavingsEntryType,
} from '../validators/savings.js';

export type CreateTargetInput = {
  id?: string;
  name: string;
  targetAmount: number;
};

export type TargetUpdate = {
  name?: string;
  targetAmount?: number;
};

export type CreateEntryInput = {
  id?: string;
  type: SavingsEntryType;
  amount: number;
  note: string;
  date: string;
};

export type ListEntriesInput = {
  limit: number;
  cursor?: string;
};

type TargetRow = typeof savingsTargets.$inferSelect;
type EntryRow = typeof savingsEntries.$inferSelect;
type TargetResponseRow = Pick<TargetRow, 'id' | 'name' | 'targetAmount' | 'createdAt'>;

export type TargetDto = {
  id: string;
  name: string;
  targetAmount: number;
  savedAmount: number;
  createdAt: string;
};

export type EntryDto = {
  id: string;
  targetId: string;
  type: SavingsEntryType;
  amount: number;
  note: string;
  date: string;
  createdAt: string;
};

function savedAmountExpression() {
  // Qualifier tabel ditulis eksplisit: Drizzle me-render `${column}` tanpa nama
  // tabel di dalam sql template, sehingga tanpa qualifier kolom akan di-resolve
  // ke tabel dalam subquery (`savings_entries`), bukan `savings_targets`.
  return sql<string>`coalesce((
    select sum(case when "se"."type" = 'deposit' then "se"."amount" else -"se"."amount" end)
    from "savings_entries" "se"
    where "se"."target_id" = "savings_targets"."id" and "se"."user_id" = "savings_targets"."user_id"
  ), 0)`;
}

function toIsoString(value: Date | string): string {
  return value instanceof Date ? value.toISOString() : new Date(value).toISOString();
}

function toTargetResponse(row: TargetResponseRow, savedAmount: number): TargetDto {
  return {
    id: row.id,
    name: row.name,
    targetAmount: row.targetAmount,
    savedAmount,
    createdAt: toIsoString(row.createdAt),
  };
}

function toEntryResponse(row: EntryRow): EntryDto {
  return {
    id: row.id,
    targetId: row.targetId,
    type: row.type,
    amount: row.amount,
    note: row.note,
    date: row.date,
    createdAt: toIsoString(row.createdAt),
  };
}

/// Baris dari runner SQL mentah (Neon HTTP / PGlite) memakai nama kolom snake_case.
/// `date` sudah di-cast ke teks di RETURNING (`date::text AS date`) agar tidak
/// diparsing sebagai Date waktu lokal lalu digeser oleh toISOString() di TZ positif.
function toRawEntryResponse(row: Record<string, unknown>): EntryDto {
  return {
    id: String(row.id),
    targetId: String(row.target_id),
    type: row.type as SavingsEntryType,
    amount: Number(row.amount),
    note: String(row.note),
    date: String(row.date),
    createdAt: toIsoString(row.created_at as Date | string),
  };
}

async function readSavedAmount(db: AppDb, uid: string, targetId: string): Promise<number> {
  const [row] = await db
    .select({
      saved: sql<string>`coalesce(sum(case when ${savingsEntries.type} = 'deposit' then ${savingsEntries.amount} else -${savingsEntries.amount} end), 0)`,
    })
    .from(savingsEntries)
    .where(and(eq(savingsEntries.targetId, targetId), eq(savingsEntries.userId, uid)));
  return Number(row?.saved ?? 0);
}

async function assertTargetOwned(db: AppDb, uid: string, targetId: string) {
  const [target] = await db
    .select({ id: savingsTargets.id })
    .from(savingsTargets)
    .where(and(eq(savingsTargets.userId, uid), eq(savingsTargets.id, targetId)))
    .limit(1);
  if (!target) {
    throw new HTTPException(404, { message: 'Target not found' });
  }
}

export async function listTargets(db: AppDb, uid: string) {
  const rows = await db
    .select({
      id: savingsTargets.id,
      name: savingsTargets.name,
      targetAmount: savingsTargets.targetAmount,
      createdAt: savingsTargets.createdAt,
      savedAmount: savedAmountExpression(),
    })
    .from(savingsTargets)
    .where(eq(savingsTargets.userId, uid))
    .orderBy(desc(savingsTargets.createdAt), desc(savingsTargets.id));

  return {
    items: rows.map((row) => toTargetResponse(row, Number(row.savedAmount))),
  };
}

function normalizeRows(result: unknown): Record<string, unknown>[] {
  const r = result as { rows?: Record<string, unknown>[] } | Record<string, unknown>[];
  if (Array.isArray(r)) return r;
  if (Array.isArray(r.rows)) return r.rows;
  return [];
}

function parseIdList(value: unknown): string[] {
  if (Array.isArray(value)) return value.map(String);
  if (typeof value === 'string') {
    try {
      const parsed = JSON.parse(value);
      return Array.isArray(parsed) ? parsed.map(String) : [];
    } catch {
      return [];
    }
  }
  return [];
}

function uuidArraySql(ids: string[]) {
  if (ids.length === 0) return sql`ARRAY[]::uuid[]`;
  return sql`ARRAY[${sql.join(ids.map((id) => sql`${id}::uuid`), sql`, `)}]`;
}

export async function listTargetsResolved(
  db: AppDb,
  uid: string,
  input: { entryIds: string[] },
) {
  const entryIds = uuidArraySql(input.entryIds);
  const result = await db.execute(sql`
    WITH
    target_rows AS (
      SELECT
        t.id::text AS id,
        t.name,
        t.target_amount AS "targetAmount",
        t.created_at AS "createdAt",
        coalesce((
          select sum(case when se.type = 'deposit' then se.amount else -se.amount end)
          from savings_entries se
          where se.target_id = t.id and se.user_id = t.user_id
        ), 0)::bigint AS "savedAmount"
      FROM savings_targets t
      WHERE t.user_id = ${uid}
      ORDER BY t.created_at DESC, t.id DESC
    ),
    applied_se AS (
      SELECT id::text AS id
      FROM savings_entries
      WHERE user_id = ${uid} AND id = ANY(${entryIds})
    )
    SELECT
      coalesce((
        SELECT json_agg(json_build_object(
          'id', tr.id,
          'name', tr.name,
          'targetAmount', tr."targetAmount",
          'savedAmount', tr."savedAmount",
          'createdAt', tr."createdAt"
        ) ORDER BY tr."createdAt" DESC, tr.id DESC)
        FROM target_rows tr
      ), '[]'::json) AS items,
      coalesce((SELECT json_agg(id ORDER BY id) FROM applied_se), '[]'::json) AS "appliedEntryIds"
  `);

  const row = normalizeRows(result)[0] ?? {};
  const itemsRaw = row.items;
  const items = (Array.isArray(itemsRaw)
    ? itemsRaw
    : typeof itemsRaw === 'string'
      ? (JSON.parse(itemsRaw) as unknown[])
      : []) as Array<Record<string, unknown>>;

  return {
    items: items.map((item) => ({
      id: String(item.id),
      name: String(item.name),
      targetAmount: Number(item.targetAmount),
      savedAmount: Number(item.savedAmount),
      createdAt: toIsoString(item.createdAt as string | Date),
    })),
    appliedEntryIds: parseIdList(row.appliedEntryIds),
  };
}

export async function createTarget(
  db: AppDb,
  uid: string,
  claims: VerifiedFirebaseToken,
  input: CreateTargetInput,
) {
  await ensureUser(db, uid, claims);
  const { id, ...fields } = input;

  if (!id) {
    const [created] = await db
      .insert(savingsTargets)
      .values({ userId: uid, ...fields })
      .returning();
    return { status: 201 as const, data: toTargetResponse(created, 0) };
  }

  const inserted = await db
    .insert(savingsTargets)
    .values({ id, userId: uid, ...fields })
    .onConflictDoNothing({ target: savingsTargets.id })
    .returning();

  if (inserted.length > 0) {
    return { status: 201 as const, data: toTargetResponse(inserted[0], 0) };
  }

  const [existing] = await db
    .select()
    .from(savingsTargets)
    .where(eq(savingsTargets.id, id))
    .limit(1);

  if (!existing || existing.userId !== uid) {
    throw new ApiError(409, 'Conflict', ERROR_CODES.ID_CONFLICT);
  }

  const savedAmount = await readSavedAmount(db, uid, existing.id);
  return { status: 200 as const, data: toTargetResponse(existing, savedAmount) };
}

export async function updateTarget(
  db: AppDb,
  uid: string,
  id: string,
  input: TargetUpdate,
) {
  const [updated] = await db
    .update(savingsTargets)
    .set(input)
    .where(and(eq(savingsTargets.userId, uid), eq(savingsTargets.id, id)))
    .returning();

  if (!updated) {
    throw new HTTPException(404, { message: 'Target not found' });
  }
  const savedAmount = await readSavedAmount(db, uid, id);
  return toTargetResponse(updated, savedAmount);
}

export async function deleteTarget(db: AppDb, uid: string, id: string) {
  const [deleted] = await db
    .delete(savingsTargets)
    .where(and(eq(savingsTargets.userId, uid), eq(savingsTargets.id, id)))
    .returning({ id: savingsTargets.id });

  if (!deleted) {
    throw new HTTPException(404, { message: 'Target not found' });
  }
}

export async function listEntries(
  db: AppDb,
  uid: string,
  targetId: string,
  input: ListEntriesInput,
) {
  await assertTargetOwned(db, uid, targetId);

  const cursor: SavingsCursor | undefined = input.cursor
    ? decodeCursor(input.cursor)
    : undefined;

  const conditions = [
    eq(savingsEntries.targetId, targetId),
    eq(savingsEntries.userId, uid),
  ];

  if (cursor) {
    const cursorCreatedAt = new Date(cursor.createdAt);
    const beforeCursor = or(
      lt(savingsEntries.date, cursor.date),
      and(
        eq(savingsEntries.date, cursor.date),
        lt(savingsEntries.createdAt, cursorCreatedAt),
      ),
      and(
        eq(savingsEntries.date, cursor.date),
        eq(savingsEntries.createdAt, cursorCreatedAt),
        lt(savingsEntries.id, cursor.id),
      ),
    );
    if (beforeCursor) conditions.push(beforeCursor);
  }

  const rows = await db
    .select()
    .from(savingsEntries)
    .where(and(...conditions))
    .orderBy(
      desc(savingsEntries.date),
      desc(savingsEntries.createdAt),
      desc(savingsEntries.id),
    )
    .limit(input.limit + 1);

  const hasMore = rows.length > input.limit;
  const page = hasMore ? rows.slice(0, input.limit) : rows;
  const last = page[page.length - 1];

  return {
    items: page.map(toEntryResponse),
    nextCursor:
      hasMore && last
        ? encodeCursor({
            date: last.date,
            createdAt: last.createdAt.toISOString(),
            id: last.id,
          })
        : null,
  };
}

/// Satu transaksi non-interaktif READ COMMITTED:
/// statement 1 mengunci baris target milik user (scope user);
/// statement 2 membaca saldo dengan snapshot BARU setelah kunci diperoleh,
/// sehingga dua penarikan/delete bersamaan tidak bisa melewati savedAmount.
const INSERT_ENTRY_SQL = `
INSERT INTO savings_entries (id, user_id, target_id, type, amount, note, date)
SELECT $1::uuid, $2::text, t.id, $4::savings_entry_type, $5::bigint, $6::text, $7::date
FROM savings_targets t
WHERE t.id = $3::uuid AND t.user_id = $2::text
  AND ($4::text = 'deposit'
       OR (SELECT coalesce(sum(case when type = 'deposit' then amount else -amount end), 0)
           FROM savings_entries WHERE target_id = t.id AND user_id = $2::text) >= $5::bigint)
ON CONFLICT (id) DO NOTHING
RETURNING id, user_id, target_id, type, amount, note, date::text AS date, created_at
`.trim();

const DELETE_ENTRY_SQL = `
DELETE FROM savings_entries
WHERE id = $1::uuid AND user_id = $2::text
  AND EXISTS (SELECT 1 FROM savings_targets t WHERE t.id = $3::uuid AND t.user_id = $2::text)
  AND (
    type = 'withdraw'
    OR (SELECT coalesce(sum(case when type = 'deposit' then amount else -amount end), 0)
        FROM savings_entries WHERE target_id = $3::uuid AND user_id = $2::text) - amount >= 0
  )
RETURNING id
`.trim();

function lockTargetStatement(targetId: string, uid: string) {
  return {
    sql: 'SELECT id FROM savings_targets WHERE id = $1 AND user_id = $2 FOR UPDATE',
    params: [targetId, uid],
  };
}

/// Idempotensi dicek lebih dulu daripada scope target: replay id milik sendiri
/// tetap 200 walau saldo target sudah berubah, dan id milik user lain 409.
async function resolveExistingEntry(db: AppDb, uid: string, id: string) {
  const [existing] = await db
    .select()
    .from(savingsEntries)
    .where(eq(savingsEntries.id, id))
    .limit(1);

  if (!existing) return undefined;
  if (existing.userId !== uid) {
    throw new ApiError(409, 'Conflict', ERROR_CODES.ID_CONFLICT);
  }
  return { status: 200 as const, data: toEntryResponse(existing) };
}

export async function createEntry(
  db: AppDb,
  runner: SavingsBatchRunner,
  uid: string,
  claims: VerifiedFirebaseToken,
  targetId: string,
  input: CreateEntryInput,
) {
  await ensureUser(db, uid, claims);
  const id = input.id ?? randomUUID();

  const existingBefore = await resolveExistingEntry(db, uid, id);
  if (existingBefore) return existingBefore;

  const [locks, inserted] = await runner.batch([
    lockTargetStatement(targetId, uid),
    {
      sql: INSERT_ENTRY_SQL,
      params: [id, uid, targetId, input.type, input.amount, input.note, input.date],
    },
  ]);

  if (!locks || locks.length === 0) {
    throw new HTTPException(404, { message: 'Target not found' });
  }
  if (inserted && inserted.length > 0) {
    return {
      status: 201 as const,
      data: toRawEntryResponse(inserted[0] as Record<string, unknown>),
    };
  }

  // Race dua POST dengan id sama: yang kalah membaca baris yang commit lebih dulu.
  const existingAfter = await resolveExistingEntry(db, uid, id);
  if (existingAfter) return existingAfter;
  throw new ApiError(409, 'Insufficient savings balance', ERROR_CODES.INSUFFICIENT_SAVINGS);
}

export async function deleteEntry(
  db: AppDb,
  runner: SavingsBatchRunner,
  uid: string,
  id: string,
) {
  const [entry] = await db
    .select()
    .from(savingsEntries)
    .where(and(eq(savingsEntries.id, id), eq(savingsEntries.userId, uid)))
    .limit(1);
  if (!entry) {
    throw new HTTPException(404, { message: 'Entry not found' });
  }

  const [locks, deleted] = await runner.batch([
    lockTargetStatement(entry.targetId, uid),
    {
      sql: DELETE_ENTRY_SQL,
      params: [id, uid, entry.targetId],
    },
  ]);

  if (!locks || locks.length === 0) {
    throw new HTTPException(404, { message: 'Target not found' });
  }
  if (!deleted || deleted.length === 0) {
    // Race dua DELETE id sama: yang kalah memeriksa apakah entri sudah dihapus
    // oleh request sebelumnya (404) atau masih ada tapi guard saldo menolak (409).
    const [remaining] = await db
      .select({ id: savingsEntries.id })
      .from(savingsEntries)
      .where(and(eq(savingsEntries.id, id), eq(savingsEntries.userId, uid)))
      .limit(1);
    if (!remaining) {
      throw new HTTPException(404, { message: 'Entry not found' });
    }
    throw new ApiError(409, 'Insufficient savings balance', ERROR_CODES.INSUFFICIENT_SAVINGS);
  }
}

