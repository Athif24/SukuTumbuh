import { and, desc, eq, lt, or, sql } from 'drizzle-orm';
import { HTTPException } from 'hono/http-exception';

import { transactions, users } from '../db/schema.js';
import type { AppDb, VerifiedFirebaseToken } from '../middleware/auth.js';
import {
  decodeCursor,
  encodeCursor,
  type TransactionCursor,
  type TransactionType,
} from '../validators/transactions.js';

export type TransactionInput = {
  type: TransactionType;
  amount: number;
  description: string;
  date: string;
};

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
  input: TransactionInput,
) {
  await ensureUser(db, uid, claims);
  const [created] = await db
    .insert(transactions)
    .values({ userId: uid, ...input })
    .returning();
  return toResponse(created);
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

export async function getTransactionsSummary(db: AppDb, uid: string) {
  const [row] = await db
    .select({
      totalIncome: sql<string>`coalesce(sum(case when ${transactions.type} = 'income' then ${transactions.amount} else 0 end), 0)`,
      totalExpense: sql<string>`coalesce(sum(case when ${transactions.type} = 'expense' then ${transactions.amount} else 0 end), 0)`,
    })
    .from(transactions)
    .where(eq(transactions.userId, uid));

  const totalIncome = Number(row?.totalIncome ?? 0);
  const totalExpense = Number(row?.totalExpense ?? 0);
  return {
    totalIncome,
    totalExpense,
    balance: totalIncome - totalExpense,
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
