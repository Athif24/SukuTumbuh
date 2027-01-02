import { z } from 'zod';

import { MAX_SAVINGS_AMOUNT } from '../db/schema.js';
import {
  cursorSchema,
  dateSchema,
  decodeCursor,
  DEFAULT_TRANSACTION_LIMIT,
  encodeCursor,
  MAX_SUMMARY_CANDIDATE_IDS,
  MAX_TRANSACTION_LIMIT,
  transactionIdSchema,
} from './transactions.js';

export const savingsIdSchema = z.uuid();
export const savingsEntryTypeSchema = z.enum(['deposit', 'withdraw']);
export type SavingsEntryType = z.infer<typeof savingsEntryTypeSchema>;

const amountSchema = z.number().int().positive().max(MAX_SAVINGS_AMOUNT);
const nameSchema = z.string().trim().min(1).max(50);
const noteSchema = z.string().trim().max(100).default('');

export const createTargetSchema = z
  .object({
    id: savingsIdSchema.optional(),
    name: nameSchema,
    targetAmount: amountSchema,
  })
  .strict();

export const updateTargetSchema = z
  .object({
    name: nameSchema.optional(),
    targetAmount: amountSchema.optional(),
  })
  .strict()
  .refine((data) => Object.keys(data).length > 0, 'Empty update');

export const createEntrySchema = z
  .object({
    id: savingsIdSchema.optional(),
    type: savingsEntryTypeSchema,
    amount: amountSchema,
    note: noteSchema,
    date: dateSchema,
  })
  .strict();

export const listEntriesQuerySchema = z.object({
  limit: z.coerce
    .number()
    .int()
    .min(1)
    .max(MAX_TRANSACTION_LIMIT)
    .default(DEFAULT_TRANSACTION_LIMIT),
  cursor: z.string().optional(),
});

export const savingsResolveSchema = z
  .object({
    entryIds: z.array(savingsIdSchema).max(MAX_SUMMARY_CANDIDATE_IDS).default([]),
  })
  .strict();

export type SavingsResolveInput = z.infer<typeof savingsResolveSchema>;

export type SavingsCursor = z.infer<typeof cursorSchema>;

export { decodeCursor, encodeCursor, MAX_SUMMARY_CANDIDATE_IDS, transactionIdSchema };
