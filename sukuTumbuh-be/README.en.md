# sukuTumbuh-be

[Bahasa Indonesia](README.md) | English

The SukuTumbuh backend uses HonoJS + TypeScript, Neon (PostgreSQL), Drizzle ORM, and Zod. Deployment target: Vercel.

## Requirements
- Node.js >= 22.12
- A Neon (PostgreSQL) account with the `DATABASE_URL` connection string
- A Firebase project with `FIREBASE_PROJECT_ID` (for verifying ID tokens at `/me`, without a service account)

## Local setup
```sh
npm install
cp .env.example .env
```
Fill in the variables in `.env` (`.env` is not stored in Git). Do not write real values into `.env.example`. Variable names from `.env.example`:

| Variable | Purpose |
|---|---|
| `DATABASE_URL` | Neon PostgreSQL connection string |
| `PORT` | Local server port (defaults to 3000 when unset) |
| `FIREBASE_PROJECT_ID` | Firebase project ID for ID token verification |
| `FIREBASE_CLIENT_EMAIL` | Firebase service account email for creating password reset links |
| `FIREBASE_PRIVATE_KEY` | Firebase service account private key for creating password reset links |
| `SMTP_USER` | Gmail account used to send password reset emails |
| `SMTP_PASS` | Gmail App Password used to send password reset emails |

`FIREBASE_CLIENT_EMAIL`, `FIREBASE_PRIVATE_KEY`, `SMTP_USER`, and `SMTP_PASS` are required for the password reset feature.

## Scripts
| Command | Purpose |
|---|---|
| `npm run dev` | Run the local server with `tsx watch` (`src/dev.ts`), default port 3000 |
| `npm run typecheck` | Run `tsc --noEmit` |
| `npm test` | Run auth/401, transaction, and savings tests (PGlite + original SQL migrations) with `tsx --test` |
| `npm run db:generate` | Generate a migration file from `src/db/schema.ts` |
| `npm run db:migrate` | Run migrations against the database |
| `npm run db:push` | Push the schema directly to the database (for local development) |

`drizzle.config.ts` loads `.env` automatically via `import 'dotenv/config'`.

## Database migrations
After filling in `DATABASE_URL`, run the migrations:

```sh
npm run db:migrate
```

Migration files live in `drizzle/`. Use `npm run db:generate` to create a new migration from `src/db/schema.ts`; `npm run db:push` is for local development only.

## Endpoints
All `/me`, `/transactions`, and `/savings` endpoints require the `Authorization: Bearer <Firebase ID token>` header (verified with Google public keys, RS256, `iss`/`aud` matching `FIREBASE_PROJECT_ID`, 60-second clock tolerance). A missing or invalid token returns `401 { "error": "Unauthorized" }`.

- `GET /health` → `{ "status": "ok" }` (no auth)
- `GET /me` → creates a profile from token claims if none exists, then returns `{ firebaseUid, email, name, createdAt }`
- `PATCH /me` → update `name` (string 1–100 characters after trim), returns the updated profile
- `DELETE /me` → deletes the profile in the database (`204`) along with all transactions belonging to that user (FK cascade); Firebase account deletion is done on mobile

### Transactions
Each transaction belongs only to the authenticated user; another user's data or a non-existent id → `404`, invalid input → `400`.

- `POST /transactions` → creates a transaction, automatically creates a `users` row if none exists. Body: `{ id?: UUID, type: "income"|"expense", amount: integer > 0 up to 1000000000000, description: string 1–100 after trim, date: "YYYY-MM-DD" }`. The optional `id` (client-generated UUID) makes the endpoint safe to retry for the offline queue: new `id` → `201`; existing `id` owned by the same user → `200` with the stored data (body ignored, not overwritten); `id` owned by another user → `409 { "error": "Conflict" }` without leaking data. Without `id` → `201` with an automatic UUID as before. Idempotency uses `INSERT ... ON CONFLICT (id) DO NOTHING RETURNING` followed by `SELECT`, so it is safe for concurrent requests; no migration is needed because `transactions.id` is already `uuid PRIMARY KEY`.
- `GET /transactions?type=&limit=&cursor=` → `{ items, nextCursor }`, ordered `date DESC, created_at DESC, id DESC`; `limit` 1–100 (default 20), optional `type` (`income`/`expense`), `cursor` Base64URL from the previous page's `nextCursor` (`null` when exhausted)
- `GET /transactions/summary` → `{ totalIncome, totalExpense, totalSavings, balance }` (rupiah amounts, `0` when empty). `totalSavings = SUM(deposit) - SUM(withdraw)` across all savings entries owned by the user; `balance = totalIncome - totalExpense - totalSavings`. `totalSavings` is added additively (older mobile clients reading only the 3 original fields keep working); deleting a target deletes its entries via FK cascade so the money returns to `balance` without creating a new transaction.
- `GET /transactions/statistics?month=YYYY-MM&today=YYYY-MM-DD` → per-user transaction statistics (returns totals and divisors, not averages, so mobile can add queued offline entries). Auth required.
  - Query: `month` (`YYYY-MM`, required), `today` (`YYYY-MM-DD`, required, local device date).
  - Response: `{ month, today, firstTransactionDate, selected, weekDivisor, threeMonths, topExpenses }`.
    - `firstTransactionDate`: `MIN(date)` of the user's transactions (income/expense) with `date <= today`, or `null` if none; not limited to the selected month.
    - `selected`: `{ from, to, totalIncome, totalExpense }`. `from` = first day of the selected month. `to` = `today` if the selected month is the current month, otherwise the last day of the selected month. Only transactions with `date <= to` are counted (transactions after `today` are excluded; savings are excluded).
    - `weekDivisor`: current month = `min(4, ceil(day of today / 7))`; past month = `4`.
    - `threeMonths`: `{ from, to, totalIncome, totalExpense, divisor }` for the selected month and the 2 preceding months. `from` stays the first day (`selected - 2`), `to` equals `selected.to`. `divisor` = month difference from `firstTransactionDate` to the selected month + 1, clamped to 1..3; if `firstTransactionDate` is null or the selected month is earlier than the first transaction month, the result is `1`.
    - `topExpenses`: up to 3 largest expenses in `selected` (`id`, `description`, `amount`, `date`), stable order `amount DESC, date DESC, created_at DESC, id DESC`.
  - Errors: `400` if the query is invalid or `month` is after `today`; `401` if the token is missing/invalid. With no data, totals are `0` and `topExpenses` is `[]`.
- `PATCH /transactions/:id` → update some or all valid fields, returns the updated transaction
- `DELETE /transactions/:id` → deletes the transaction (`204`)

### Savings (`/savings`)

All data is scoped per `firebaseUid`. Missing target or one owned by another user → `404`; invalid input → `400`; maximum amount is the same as transactions (`1000000000000`). Date format `date: "YYYY-MM-DD"` (same bounds as transactions); `note` 0–100 characters after trim, may be `''`.

- `GET /savings/targets` → `{ items: [{ id, name, targetAmount, savedAmount, createdAt }] }`, ordered `createdAt DESC, id DESC`; `savedAmount = SUM(deposit) - SUM(withdraw)` of that target's entries.
- `POST /savings/targets` → body `{ id?: UUID, name: string 1–50 after trim, targetAmount: integer > 0 }`; optional client `id` (idempotent): `201` new, `200` replay of own target (body ignored), `409 { "error": "Conflict", "code": "ID_CONFLICT" }` if the id belongs to another user. Without `id` → `201` with an automatic UUID.
- `PATCH /savings/targets/:id` → update `name` and/or `targetAmount` (at least one field), returns the updated target including `savedAmount`.
- `DELETE /savings/targets/:id` → `204`; deletes the target and all its entries (FK cascade), so its amount returns to `balance` via the reduced `totalSavings`.
- `GET /savings/targets/:id/entries?limit=&cursor=` → `{ items: [{ id, targetId, type, amount, note, date, createdAt }], nextCursor }`, ordered `date DESC, created_at DESC, id DESC`, `limit` 1–100 (default 20), `cursor` Base64URL as in `/transactions`.
- `POST /savings/targets/:id/entries` → body `{ id?: UUID, type: "deposit"|"withdraw", amount: integer > 0, note?: string 0–100 (default ''), date: "YYYY-MM-DD" }`; returns **the entry DTO only** (`{ id, targetId, type, amount, note, date, createdAt }`). Optional `id` is idempotent: `201` new, `200` replay of own entry (body ignored, including when `savedAmount` has since changed), `409 ID_CONFLICT` if the id belongs to another user. Missing target or one owned by another user → `404`. Withdrawal exceeding `savedAmount` → `409 { "error": "Insufficient savings balance", "code": "INSUFFICIENT_SAVINGS" }`. Deposits may exceed `targetAmount` and are not limited by the available balance.
- `DELETE /savings/entries/:id` → `204`; `404` if the entry does not exist or belongs to another user; `409 INSUFFICIENT_SAVINGS` if deleting a `deposit` would make the target's `savedAmount` negative (deleting a `withdraw` is always allowed).

**Concurrency (READ COMMITTED, no `saved_amount` and no `40001` retry):** entry mutations use a single non-interactive transaction (`sql.transaction(..., { isolationLevel: 'ReadCommitted' })` in production; runner injectable in PGlite tests) containing statement 1 `SELECT id FROM savings_targets WHERE id = $1 AND user_id = $2 FOR UPDATE`, then statement 2 `INSERT ... ON CONFLICT (id) DO NOTHING` (or `DELETE`) which **also** checks target ownership and `savedAmount` against the new snapshot. The target lock serializes two concurrent mutations; statement 2 sees the balance after the previous commit, so `savedAmount` never goes negative and idempotency is preserved.

**Error contract for the mobile offline queue:**

| Response | Queue action |
|---|---|
| network / `401` / `500` / `503` | `pending` + `break` (retry) |
| `400` | `Gagal` (`bad_request`) + `continue` |
| `409 { code: "ID_CONFLICT" }` | `Gagal` (`conflict`) + `continue`; fix with a new UUID |
| `409 INSUFFICIENT_SAVINGS` (POST entry or DELETE entry) | `Gagal` + `continue`, **do not hold the queue**; change the amount or delete and recreate |
| `404` on `DELETE` / `PATCH` | treated as success (already deleted) |
| `404` on `POST /savings/targets/:id/entries` | if the target is still in the queue → **wait + `continue`** (mobile sends `POST target` first, no placeholder); if the target is not in the queue → `Gagal` with the message "target sudah dihapus" |
| `200` replay | confirm and remove the queue item |

**Mobile behavior notes (savings entries):**
- Savings entries **cannot be edited on mobile**. To change one, delete the entry and record it again.
- There is no `PATCH /savings/entries/:id`.

## Deploy Vercel
`src/index.ts` exports the Hono app as `export default app` (without starting a server itself). Set `DATABASE_URL`, `FIREBASE_PROJECT_ID`, `FIREBASE_CLIENT_EMAIL`, `FIREBASE_PRIVATE_KEY`, `SMTP_USER`, and `SMTP_PASS` in your Vercel project settings. All relative imports use the `.js` extension so they work when run as ESM.

## Dependency note
`jwks-rsa` is overridden to `^3.2.2` in `package.json` (`overrides`). **Do not remove it**: version 4 fails on Vercel with `ERR_REQUIRE_ESM` because it is incompatible with `firebase-admin`, which uses CJS.

## Password reset email
`POST /api/auth/forgot-password` sends a password reset link via Gmail SMTP (`smtp.gmail.com`, port `465`, `secure: true`) using `SMTP_USER` and `SMTP_PASS`; the link is generated by `firebase-admin` (`generatePasswordResetLink`) using `FIREBASE_CLIENT_EMAIL`, `FIREBASE_PRIVATE_KEY`, and `FIREBASE_PROJECT_ID`.

Rate limiting is stored in Neon in the `password_reset_attempts` table (60-second cooldown per email; 5 requests per hour per email, 10 per hour per IP, 100 per day globally); when limited, the response is `429` with a `Retry-After` header. The success response is intentionally neutral: `Jika email terdaftar, tautan sudah dikirim. Cek Kotak Masuk, lalu folder Spam.` Emails may land in **Spam**, so check that folder too.
