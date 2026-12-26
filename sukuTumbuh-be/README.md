# sukutumbuh-be

Backend SukuTumbuh menggunakan HonoJS + TypeScript, Neon (PostgreSQL), Drizzle ORM, dan Zod. Target deployment: Vercel.

## Persyaratan
- Node.js >= 22.12
- Akun Neon (PostgreSQL) dengan connection string `DATABASE_URL`
- Project Firebase dengan `FIREBASE_PROJECT_ID` (untuk verifikasi ID token di `/me`, tanpa service account)

## Setup lokal
```sh
npm install
cp .env.example .env
```
Isi `DATABASE_URL` dan `FIREBASE_PROJECT_ID` di file `.env` (file `.env` tidak tersimpan di Git). Jangan menulis nilai asli ke `.env.example`.

## Script
| Perintah | Fungsi |
|---|---|
| `npm run dev` | Menjalankan server lokal dengan `tsx watch` (`src/dev.ts`), default port 3000 |
| `npm run typecheck` | Menjalankan `tsc --noEmit` |
| `npm test` | Menjalankan test auth/401 dan transaksi (PGlite + migrasi SQL asli) dengan `tsx --test` |
| `npm run db:generate` | Generate file migrasi dari `src/db/schema.ts` |
| `npm run db:migrate` | Menjalankan migrasi ke database |
| `npm run db:push` | Push skema langsung ke database (untuk pengembangan lokal) |

`drizzle.config.ts` memuat `.env` otomatis melalui `import 'dotenv/config'`.

## Endpoint
Semua endpoint `/me` dan `/transactions` memerlukan header `Authorization: Bearer <Firebase ID token>` (diverifikasi dengan public key Google, RS256, `iss`/`aud` sesuai `FIREBASE_PROJECT_ID`, toleransi jam 60 detik). Token tidak ada atau tidak valid → `401 { "error": "Unauthorized" }`.

- `GET /health` → `{ "status": "ok" }` (tanpa auth)
- `GET /me` → membuat profil dari klaim token bila belum ada, lalu mengembalikan `{ firebaseUid, email, name, createdAt }`
- `PATCH /me` → ubah `name` (string 1–100 karakter setelah trim), mengembalikan profil terbaru
- `DELETE /me` → menghapus profil di database (`204`) beserta seluruh transaksi milik user tersebut (FK cascade); penghapusan akun Firebase dilakukan di mobile

### Transaksi
Setiap transaksi hanya milik user yang terautentikasi; data user lain atau id yang tidak ada → `404`, input tidak valid → `400`.

- `POST /transactions` → membuat transaksi, otomatis membuat baris `users` bila belum ada. Body: `{ id?: UUID, type: "income"|"expense", amount: number bulat > 0 s.d. 1000000000000, description: string 1–100 setelah trim, date: "YYYY-MM-DD" }`. Field `id` opsional (UUID buatan client) membuat endpoint aman dikirim ulang untuk antrean offline: `id` baru → `201`; `id` sudah ada milik user yang sama → `200` dengan data tersimpan (body diabaikan, tidak menimpa); `id` milik user lain → `409 { "error": "Conflict" }` tanpa membocorkan data. Tanpa `id` → `201` dengan UUID otomatis seperti sebelumnya. Idempotensi memakai `INSERT ... ON CONFLICT (id) DO NOTHING RETURNING` lalu `SELECT`, sehingga aman untuk request bersamaan; tidak memerlukan migrasi karena `transactions.id` sudah `uuid PRIMARY KEY`.
- `GET /transactions?type=&limit=&cursor=` → `{ items, nextCursor }`, urut `date DESC, created_at DESC, id DESC`; `limit` 1–100 (default 20), `type` opsional (`income`/`expense`), `cursor` Base64URL dari `nextCursor` halaman sebelumnya (`null` jika sudah habis)
- `GET /transactions/summary` → `{ totalIncome, totalExpense, balance }` (angka rupiah, `0` bila kosong)
- `PATCH /transactions/:id` → ubah sebagian/seluruh field yang valid, mengembalikan transaksi terbaru
- `DELETE /transactions/:id` → menghapus transaksi (`204`)

## Deploy Vercel
`src/index.ts` mengekspor app Hono sebagai `export default app` (tanpa menjalankan server sendiri). Set environment variable `DATABASE_URL` dan `FIREBASE_PROJECT_ID` di pengaturan project Vercel. Semua import relatif memakai ekstensi `.js` agar aman saat dijalankan sebagai ESM.
