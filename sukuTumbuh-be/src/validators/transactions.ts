import { HTTPException } from 'hono/http-exception';
import { z } from 'zod';

import { MAX_TRANSACTION_AMOUNT } from '../db/schema.js';

export const DEFAULT_TRANSACTION_LIMIT = 20;
export const MAX_TRANSACTION_LIMIT = 100;
const MIN_DATE = '1900-01-01';
const MAX_DATE = '2100-12-31';

export const transactionIdSchema = z.uuid();
export const transactionTypeSchema = z.enum(['income', 'expense']);

export function isValidCalendarDate(value: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const [year, month, day] = value.split('-').map(Number);
  if (month < 1 || month > 12 || day < 1 || day > 31) return false;
  const utc = new Date(Date.UTC(year, month - 1, day));
  return (
    utc.getUTCFullYear() === year &&
    utc.getUTCMonth() === month - 1 &&
    utc.getUTCDate() === day
  );
}

export const dateSchema = z
  .string()
  .refine(isValidCalendarDate, 'Invalid date')
  .refine((value) => value >= MIN_DATE && value <= MAX_DATE, 'Date out of range');

const amountSchema = z.number().int().positive().max(MAX_TRANSACTION_AMOUNT);
const descriptionSchema = z.string().trim().min(1).max(100);

export const createTransactionSchema = z
  .object({
    id: transactionIdSchema.optional(),
    type: transactionTypeSchema,
    amount: amountSchema,
    description: descriptionSchema,
    date: dateSchema,
  })
  .strict();

export const updateTransactionSchema = z
  .object({
    type: transactionTypeSchema.optional(),
    amount: amountSchema.optional(),
    description: descriptionSchema.optional(),
    date: dateSchema.optional(),
  })
  .strict()
  .refine((data) => Object.keys(data).length > 0, 'Empty update');

export const listTransactionsQuerySchema = z.object({
  type: transactionTypeSchema.optional(),
  limit: z.coerce
    .number()
    .int()
    .min(1)
    .max(MAX_TRANSACTION_LIMIT)
    .default(DEFAULT_TRANSACTION_LIMIT),
  cursor: z.string().optional(),
});

export const cursorSchema = z.object({
  date: dateSchema,
  createdAt: z.iso.datetime({ offset: true }),
  id: transactionIdSchema,
});

export type TransactionCursor = z.infer<typeof cursorSchema>;
export type TransactionType = z.infer<typeof transactionTypeSchema>;

export function encodeCursor(cursor: TransactionCursor): string {
  return Buffer.from(JSON.stringify(cursor), 'utf8').toString('base64url');
}

export function decodeCursor(raw: string): TransactionCursor {
  try {
    const parsed = cursorSchema.safeParse(
      JSON.parse(Buffer.from(raw, 'base64url').toString('utf8')),
    );
    if (!parsed.success) throw new Error('Invalid cursor');
    return parsed.data;
  } catch {
    throw new HTTPException(400, { message: 'Invalid cursor' });
  }
}
