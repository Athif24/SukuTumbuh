import 'dotenv/config';
import { neon } from '@neondatabase/serverless';
import { drizzle } from 'drizzle-orm/neon-http';

import type { SavingsBatchRunner, SavingsStatement } from './runner.js';
import * as schema from './schema.js';

const databaseUrl = process.env.DATABASE_URL;

if (!databaseUrl) {
  throw new Error('DATABASE_URL is not set');
}

const sql = neon(databaseUrl);

export const db = drizzle(sql, { schema });

/// Transaksi non-interaktif READ COMMITTED (satu HTTP request) untuk operasi
/// savings yang butuh kunci `SELECT ... FOR UPDATE` sebelum statement bersyarat.
export const savingsBatchRunner: SavingsBatchRunner = {
  batch(statements: readonly SavingsStatement[]) {
    return sql.transaction(
      statements.map((statement) => sql.query(statement.sql, statement.params)),
      { isolationLevel: 'ReadCommitted' },
    ) as Promise<unknown[][]>;
  },
};
