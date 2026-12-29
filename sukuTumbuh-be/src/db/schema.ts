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
export const MAX_SAVINGS_AMOUNT = MAX_TRANSACTION_AMOUNT;

export const transactionType = pgEnum('transaction_type', ['income', 'expense']);
export const savingsEntryType = pgEnum('savings_entry_type', ['deposit', 'withdraw']);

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

export const savingsTargets = pgTable(
  'savings_targets',
  {
    id: uuid('id').defaultRandom().primaryKey(),
    userId: text('user_id')
      .notNull()
      .references(() => users.firebaseUid, { onDelete: 'cascade' }),
    name: text('name').notNull(),
    targetAmount: bigint('target_amount', { mode: 'number' }).notNull(),
    createdAt: timestamp('created_at', { withTimezone: true, precision: 3 })
      .defaultNow()
      .notNull(),
  },
  (table) => [
    index('savings_targets_user_id_idx').on(table.userId),
    check('savings_targets_name_len', sql`char_length(${table.name}) BETWEEN 1 AND 50`),
    check(
      'savings_targets_amount_range',
      sql.raw(`"savings_targets"."target_amount" > 0 AND "savings_targets"."target_amount" <= ${MAX_SAVINGS_AMOUNT}`),
    ),
  ],
);

export const savingsEntries = pgTable(
  'savings_entries',
  {
    id: uuid('id').defaultRandom().primaryKey(),
    userId: text('user_id')
      .notNull()
      .references(() => users.firebaseUid, { onDelete: 'cascade' }),
    targetId: uuid('target_id')
      .notNull()
      .references(() => savingsTargets.id, { onDelete: 'cascade' }),
    type: savingsEntryType('type').notNull(),
    amount: bigint('amount', { mode: 'number' }).notNull(),
    note: text('note').notNull(),
    date: date('date').notNull(),
    createdAt: timestamp('created_at', { withTimezone: true, precision: 3 })
      .defaultNow()
      .notNull(),
  },
  (table) => [
    index('savings_entries_user_id_idx').on(table.userId),
    index('savings_entries_target_id_date_created_at_id_idx').on(
      table.targetId,
      table.date,
      table.createdAt,
      table.id,
    ),
    check(
      'savings_entries_amount_range',
      sql.raw(`"savings_entries"."amount" > 0 AND "savings_entries"."amount" <= ${MAX_SAVINGS_AMOUNT}`),
    ),
    check('savings_entries_note_len', sql`char_length(${table.note}) <= 100`),
  ],
);

export const passwordResetAttempts = pgTable(
  'password_reset_attempts',
  {
    id: uuid('id').defaultRandom().primaryKey(),
    emailHash: text('email_hash').notNull(),
    ipHash: text('ip_hash').notNull(),
    createdAt: timestamp('created_at', { withTimezone: true, precision: 3 })
      .defaultNow()
      .notNull(),
  },
  (table) => [
    index('password_reset_attempts_email_created_idx').on(
      table.emailHash,
      table.createdAt,
    ),
    index('password_reset_attempts_ip_created_idx').on(
      table.ipHash,
      table.createdAt,
    ),
    index('password_reset_attempts_created_idx').on(table.createdAt),
  ],
);
