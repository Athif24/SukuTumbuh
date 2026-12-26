import { sql } from 'drizzle-orm';
import {
  bigint,
  check,
  date,
  index,
  pgEnum,
  pgTable,
  text,
  timestamp,
  uuid,
} from 'drizzle-orm/pg-core';

export const MAX_TRANSACTION_AMOUNT = 1_000_000_000_000;

export const transactionType = pgEnum('transaction_type', ['income', 'expense']);

export const users = pgTable('users', {
  firebaseUid: text('firebase_uid').primaryKey(),
  email: text('email'),
  name: text('name'),
  createdAt: timestamp('created_at', { withTimezone: true }).defaultNow().notNull(),
});

export const transactions = pgTable(
  'transactions',
  {
    id: uuid('id').defaultRandom().primaryKey(),
    userId: text('user_id')
      .notNull()
      .references(() => users.firebaseUid, { onDelete: 'cascade' }),
    type: transactionType('type').notNull(),
    amount: bigint('amount', { mode: 'number' }).notNull(),
    description: text('description').notNull(),
    date: date('date').notNull(),
    createdAt: timestamp('created_at', { withTimezone: true, precision: 3 })
      .defaultNow()
      .notNull(),
  },
  (table) => [
    index('transactions_user_id_date_idx').on(table.userId, table.date),
    check(
      'transactions_amount_range',
      sql.raw(`"transactions"."amount" > 0 AND "transactions"."amount" <= ${MAX_TRANSACTION_AMOUNT}`),
    ),
    check(
      'transactions_description_len',
      sql`char_length(${table.description}) BETWEEN 1 AND 100`,
    ),
  ],
);
