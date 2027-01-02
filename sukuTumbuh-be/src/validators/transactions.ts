import { HTTPException } from 'hono/http-exception';
import { z } from 'zod';

import { MAX_TRANSACTION_AMOUNT } from '../db/schema.js';

export const DEFAULT_TRANSACTION_LIMIT = 20;
export const MAX_TRANSACTION_LIMIT = 100;
export const MAX_SUMMARY_CANDIDATE_IDS = 500;
const MIN_DATE = '1900-01-01';
const MAX_DATE = '2100-12-31';
const MIN_MONTH = '1900-01';
const MAX_MONTH = '2100-12';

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

export function isValidMonth(value: string): boolean {
  if (!/^\d{4}-\d{2}$/.test(value)) return false;
  const month = Number(value.slice(5, 7));
  return month >= 1 && month <= 12;
}

export const monthSchema = z
  .string()
  .refine(isValidMonth, 'Invalid month')
  .refine((value) => value >= MIN_MONTH && value <= MAX_MONTH, 'Month out of range');

export type MonthString = z.infer<typeof monthSchema>;

export function monthOfDate(date: string): string {
  return date.slice(0, 7);
}

export function monthStart(month: string): string {
  return `${month}-01`;
}

export function monthEnd(month: string): string {
  const [year, monthNum] = month.split('-').map(Number);
  const lastDay = new Date(Date.UTC(year, monthNum, 0)).getUTCDate();
  return `${month}-${String(lastDay).padStart(2, '0')}`;
}

export function shiftMonth(month: string, delta: number): string {
  const [year, monthNum] = month.split('-').map(Number);
  const total = year * 12 + (monthNum - 1) + delta;
  const nextYear = Math.floor(total / 12);
  const nextMonth = (total % 12) + 1;
  return `${String(nextYear).padStart(4, '0')}-${String(nextMonth).padStart(2, '0')}`;
}

export function monthDiff(fromMonth: string, toMonth: string): number {
  const [fromYear, fromMonthNum] = fromMonth.split('-').map(Number);
  const [toYear, toMonthNum] = toMonth.split('-').map(Number);
  return (toYear * 12 + (toMonthNum - 1)) - (fromYear * 12 + (fromMonthNum - 1));
}

export function weekDivisorForMonth(month: string, today: string): number {
  if (month !== monthOfDate(today)) return 4;
  const dayOfMonth = Number(today.slice(8, 10));
  return Math.min(4, Math.ceil(dayOfMonth / 7));
}

export function clampMonthDivisor(
  firstTransactionDate: string | null,
  selectedMonth: string,
): number {
  if (!firstTransactionDate) return 1;
  const firstMonth = monthOfDate(firstTransactionDate);
  if (selectedMonth < firstMonth) return 1;
  const diff = monthDiff(firstMonth, selectedMonth) + 1;
  return Math.max(1, Math.min(3, diff));
}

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

export const statisticsQuerySchema = z
  .object({
    month: monthSchema,
    today: dateSchema,
  })
  .strict();

export type StatisticsQuery = z.infer<typeof statisticsQuerySchema>;

export const summaryResolveSchema = z
  .object({
    transactionIds: z.array(transactionIdSchema).max(MAX_SUMMARY_CANDIDATE_IDS).default([]),
    savingsEntryIds: z.array(transactionIdSchema).max(MAX_SUMMARY_CANDIDATE_IDS).default([]),
  })
  .strict();

export type SummaryResolveInput = z.infer<typeof summaryResolveSchema>;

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
