import { and, desc, eq, gte, lte, lt, or, sql } from 'drizzle-orm';
import { HTTPException } from 'hono/http-exception';

import { savingsEntries, transactions, users } from '../db/schema.js';
import type { AppDb, VerifiedFirebaseToken } from '../middleware/auth.js';
import {
  clampMonthDivisor,
  decodeCursor,
  encodeCursor,
  monthEnd,
  monthOfDate,
  monthStart,
  shiftMonth,
  type StatisticsQuery,
  type SummaryResolveInput,
  type TransactionCursor,
  type TransactionType,
  weekDivisorForMonth,
} from '../validators/transactions.js';

export type TransactionInput = {
  type: TransactionType;
  amount: number;
  description: string;
  date: string;
};

export type CreateTransactionInput = TransactionInput & { id?: string };

export type TransactionUpdate = Partial<TransactionInput>;

export type ListTransactionsInput = {
  type?: TransactionType;
  limit: number;
  cursor?: string;
};

function toResponse(row: typeof transactions.$inferSelect) {
  return {
    id: row.id,
    type: row.type,
    amount: row.amount,
    description: row.description,
    date: row.date,
    createdAt: row.createdAt.toISOString(),
  };
}

export async function ensureUser(
  db: AppDb,
  uid: string,
  claims: VerifiedFirebaseToken,
) {
  await db
    .insert(users)
    .values({ firebaseUid: uid, email: claims.email, name: claims.name })
    .onConflictDoNothing({ target: users.firebaseUid });
}

export async function createTransaction(
  db: AppDb,
  uid: string,
  claims: VerifiedFirebaseToken,
  input: CreateTransactionInput,
) {
  await ensureUser(db, uid, claims);
  const { id, ...fields } = input;

  if (!id) {
    const [created] = await db
      .insert(transactions)
      .values({ userId: uid, ...fields })
      .returning();
    return { status: 201 as const, data: toResponse(created) };
  }

  const inserted = await db
    .insert(transactions)
    .values({ id, userId: uid, ...fields })
    .onConflictDoNothing({ target: transactions.id })
    .returning();

  if (inserted.length > 0) {
    return { status: 201 as const, data: toResponse(inserted[0]) };
  }

  const [existing] = await db
    .select()
    .from(transactions)
    .where(eq(transactions.id, id))
    .limit(1);

  if (!existing || existing.userId !== uid) {
    throw new HTTPException(409, { message: 'Conflict' });
  }

  return { status: 200 as const, data: toResponse(existing) };
}

export async function listTransactions(
  db: AppDb,
  uid: string,
  input: ListTransactionsInput,
) {
  const cursor: TransactionCursor | undefined = input.cursor
    ? decodeCursor(input.cursor)
    : undefined;

  const conditions = [eq(transactions.userId, uid)];
  if (input.type) conditions.push(eq(transactions.type, input.type));

  if (cursor) {
    const cursorCreatedAt = new Date(cursor.createdAt);
    const beforeCursor = or(
      lt(transactions.date, cursor.date),
      and(
        eq(transactions.date, cursor.date),
        lt(transactions.createdAt, cursorCreatedAt),
      ),
      and(
        eq(transactions.date, cursor.date),
        eq(transactions.createdAt, cursorCreatedAt),
        lt(transactions.id, cursor.id),
      ),
    );
    if (beforeCursor) conditions.push(beforeCursor);
  }

  const rows = await db
    .select()
    .from(transactions)
    .where(and(...conditions))
    .orderBy(
      desc(transactions.date),
      desc(transactions.createdAt),
      desc(transactions.id),
    )
    .limit(input.limit + 1);

  const hasMore = rows.length > input.limit;
  const page = hasMore ? rows.slice(0, input.limit) : rows;
  const last = page[page.length - 1];

  return {
    items: page.map(toResponse),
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

export async function getTransactionsSummary(db: AppDb, uid: string) {
  const [row] = await db
    .select({
      totalIncome: sql<string>`coalesce(sum(case when ${transactions.type} = 'income' then ${transactions.amount} else 0 end), 0)`,
      totalExpense: sql<string>`coalesce(sum(case when ${transactions.type} = 'expense' then ${transactions.amount} else 0 end), 0)`,
      totalSavings: sql<string>`coalesce((
        select sum(case when ${savingsEntries.type} = 'deposit' then ${savingsEntries.amount} else -${savingsEntries.amount} end)
        from ${savingsEntries}
        where ${savingsEntries.userId} = ${uid}
      ), 0)`,
    })
    .from(transactions)
    .where(eq(transactions.userId, uid));

  const totalIncome = Number(row?.totalIncome ?? 0);
  const totalExpense = Number(row?.totalExpense ?? 0);
  const totalSavings = Number(row?.totalSavings ?? 0);
  return {
    totalIncome,
    totalExpense,
    totalSavings,
    balance: totalIncome - totalExpense - totalSavings,
  };
}

function uuidArraySql(ids: string[]) {
  if (ids.length === 0) return sql`ARRAY[]::uuid[]`;
  return sql`ARRAY[${sql.join(ids.map((id) => sql`${id}::uuid`), sql`, `)}]`;
}

export async function getTransactionsSummaryResolved(
  db: AppDb,
  uid: string,
  input: SummaryResolveInput,
) {
  const txIds = uuidArraySql(input.transactionIds);
  const seIds = uuidArraySql(input.savingsEntryIds);
  const result = await db.execute(sql`
    WITH
    tx_totals AS (
      SELECT
        coalesce(sum(case when type = 'income' then amount else 0 end), 0)::bigint AS total_income,
        coalesce(sum(case when type = 'expense' then amount else 0 end), 0)::bigint AS total_expense
      FROM transactions
      WHERE user_id = ${uid}
    ),
    sav_total AS (
      SELECT coalesce(sum(case when type = 'deposit' then amount else -amount end), 0)::bigint AS total_savings
      FROM savings_entries
      WHERE user_id = ${uid}
    ),
    applied_tx AS (
      SELECT id::text AS id
      FROM transactions
      WHERE user_id = ${uid} AND id = ANY(${txIds})
    ),
    applied_se AS (
      SELECT id::text AS id
      FROM savings_entries
      WHERE user_id = ${uid} AND id = ANY(${seIds})
    )
    SELECT
      (SELECT total_income FROM tx_totals) AS "totalIncome",
      (SELECT total_expense FROM tx_totals) AS "totalExpense",
      (SELECT total_savings FROM sav_total) AS "totalSavings",
      coalesce((SELECT json_agg(id ORDER BY id) FROM applied_tx), '[]'::json) AS "appliedTransactionIds",
      coalesce((SELECT json_agg(id ORDER BY id) FROM applied_se), '[]'::json) AS "appliedSavingsEntryIds"
  `);

  const row = normalizeRows(result)[0] ?? {};
  const totalIncome = Number(row.totalIncome ?? 0);
  const totalExpense = Number(row.totalExpense ?? 0);
  const totalSavings = Number(row.totalSavings ?? 0);
  return {
    totalIncome,
    totalExpense,
    totalSavings,
    balance: totalIncome - totalExpense - totalSavings,
    appliedTransactionIds: parseIdList(row.appliedTransactionIds),
    appliedSavingsEntryIds: parseIdList(row.appliedSavingsEntryIds),
  };
}

export async function updateTransaction(
  db: AppDb,
  uid: string,
  id: string,
  input: TransactionUpdate,
) {
  const [updated] = await db
    .update(transactions)
    .set(input)
    .where(and(eq(transactions.userId, uid), eq(transactions.id, id)))
    .returning();

  if (!updated) {
    throw new HTTPException(404, { message: 'Transaction not found' });
  }
  return toResponse(updated);
}

export async function deleteTransaction(db: AppDb, uid: string, id: string) {
  const [deleted] = await db
    .delete(transactions)
    .where(and(eq(transactions.userId, uid), eq(transactions.id, id)))
    .returning({ id: transactions.id });

  if (!deleted) {
    throw new HTTPException(404, { message: 'Transaction not found' });
  }
}

export async function getTransactionsStatistics(
  db: AppDb,
  uid: string,
  input: StatisticsQuery,
) {
  const todayMonth = monthOfDate(input.today);
  if (input.month > todayMonth) {
    throw new HTTPException(400, { message: 'Invalid month' });
  }

  const selectedFrom = monthStart(input.month);
  const selectedTo = input.month === todayMonth ? input.today : monthEnd(input.month);
  const weekDivisor = weekDivisorForMonth(input.month, input.today);

  const threeMonthsFrom = monthStart(shiftMonth(input.month, -2));
  const threeMonthsTo = selectedTo;

  const [selectedRow] = await db
    .select({
      totalIncome: sql<string>`coalesce(sum(case when ${transactions.type} = 'income' then ${transactions.amount} else 0 end), 0)`,
      totalExpense: sql<string>`coalesce(sum(case when ${transactions.type} = 'expense' then ${transactions.amount} else 0 end), 0)`,
    })
    .from(transactions)
    .where(
      and(
        eq(transactions.userId, uid),
        gte(transactions.date, selectedFrom),
        lte(transactions.date, selectedTo),
      ),
    );

  const [firstRow] = await db
    .select({ firstTransactionDate: sql<string | null>`min(${transactions.date})` })
    .from(transactions)
    .where(and(eq(transactions.userId, uid), lte(transactions.date, input.today)));

  const firstTransactionDate = firstRow?.firstTransactionDate ?? null;
  const divisor = clampMonthDivisor(firstTransactionDate, input.month);

  const [threeMonthsRow] = await db
    .select({
      totalIncome: sql<string>`coalesce(sum(case when ${transactions.type} = 'income' then ${transactions.amount} else 0 end), 0)`,
      totalExpense: sql<string>`coalesce(sum(case when ${transactions.type} = 'expense' then ${transactions.amount} else 0 end), 0)`,
    })
    .from(transactions)
    .where(
      and(
        eq(transactions.userId, uid),
        gte(transactions.date, threeMonthsFrom),
        lte(transactions.date, threeMonthsTo),
      ),
    );

  const topExpenseRows = await db
    .select({
      id: transactions.id,
      description: transactions.description,
      amount: transactions.amount,
      date: transactions.date,
    })
    .from(transactions)
    .where(
      and(
        eq(transactions.userId, uid),
        eq(transactions.type, 'expense'),
        gte(transactions.date, selectedFrom),
        lte(transactions.date, selectedTo),
      ),
    )
    .orderBy(
      desc(transactions.amount),
      desc(transactions.date),
      desc(transactions.createdAt),
      desc(transactions.id),
    )
    .limit(3);

  return {
    month: input.month,
    today: input.today,
    firstTransactionDate,
    selected: {
      from: selectedFrom,
      to: selectedTo,
      totalIncome: Number(selectedRow?.totalIncome ?? 0),
      totalExpense: Number(selectedRow?.totalExpense ?? 0),
    },
    weekDivisor,
    threeMonths: {
      from: threeMonthsFrom,
      to: threeMonthsTo,
      totalIncome: Number(threeMonthsRow?.totalIncome ?? 0),
      totalExpense: Number(threeMonthsRow?.totalExpense ?? 0),
      divisor,
    },
    topExpenses: topExpenseRows.map((row) => ({
      id: row.id,
      description: row.description,
      amount: row.amount,
      date: row.date,
    })),
  };
}
