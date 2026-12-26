/// Satu pernyataan SQL dengan parameter positional ($1, $2, ...).
export interface SavingsStatement {
  sql: string;
  params: unknown[];
}

/// Menjalankan beberapa statement dalam SATU transaksi non-interaktif READ COMMITTED.
/// Karena tiap statement mendapat snapshot baru di READ COMMITTED, statement 2
/// melihat hasil commit transaksi yang selesai setelah statement 1 melepas
/// kunci `FOR UPDATE`. Produksi memakai `sql.transaction()` dari neon-http;
/// test PGlite menyuntik implementasi berbasis `PGlite.transaction()`.
export interface SavingsBatchRunner {
  batch(statements: readonly SavingsStatement[]): Promise<unknown[][]>;
}
