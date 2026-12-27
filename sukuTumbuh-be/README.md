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
| `npm test` | Menjalankan test auth/401, transaksi, dan menabung (PGlite + migrasi SQL asli) dengan `tsx --test` |
| `npm run db:generate` | Generate file migrasi dari `src/db/schema.ts` |
| `npm run db:migrate` | Menjalankan migrasi ke database |
| `npm run db:push` | Push skema langsung ke database (untuk pengembangan lokal) |

`drizzle.config.ts` memuat `.env` otomatis melalui `import 'dotenv/config'`.

## Endpoint
Semua endpoint `/me`, `/transactions`, dan `/savings` memerlukan header `Authorization: Bearer <Firebase ID token>` (diverifikasi dengan public key Google, RS256, `iss`/`aud` sesuai `FIREBASE_PROJECT_ID`, toleransi jam 60 detik). Token tidak ada atau tidak valid â†’ `401 { "error": "Unauthorized" }`.

- `GET /health` â†’ `{ "status": "ok" }` (tanpa auth)
- `GET /me` â†’ membuat profil dari klaim token bila belum ada, lalu mengembalikan `{ firebaseUid, email, name, createdAt }`
- `PATCH /me` â†’ ubah `name` (string 1â€“100 karakter setelah trim), mengembalikan profil terbaru
- `DELETE /me` â†’ menghapus profil di database (`204`) beserta seluruh transaksi milik user tersebut (FK cascade); penghapusan akun Firebase dilakukan di mobile

### Transaksi
Setiap transaksi hanya milik user yang terautentikasi; data user lain atau id yang tidak ada â†’ `404`, input tidak valid â†’ `400`.

- `POST /transactions` â†’ membuat transaksi, otomatis membuat baris `users` bila belum ada. Body: `{ id?: UUID, type: "income"|"expense", amount: number bulat > 0 s.d. 1000000000000, description: string 1â€“100 setelah trim, date: "YYYY-MM-DD" }`. Field `id` opsional (UUID buatan client) membuat endpoint aman dikirim ulang untuk antrean offline: `id` baru â†’ `201`; `id` sudah ada milik user yang sama â†’ `200` dengan data tersimpan (body diabaikan, tidak menimpa); `id` milik user lain â†’ `409 { "error": "Conflict" }` tanpa membocorkan data. Tanpa `id` â†’ `201` dengan UUID otomatis seperti sebelumnya. Idempotensi memakai `INSERT ... ON CONFLICT (id) DO NOTHING RETURNING` lalu `SELECT`, sehingga aman untuk request bersamaan; tidak memerlukan migrasi karena `transactions.id` sudah `uuid PRIMARY KEY`.
- `GET /transactions?type=&limit=&cursor=` â†’ `{ items, nextCursor }`, urut `date DESC, created_at DESC, id DESC`; `limit` 1â€“100 (default 20), `type` opsional (`income`/`expense`), `cursor` Base64URL dari `nextCursor` halaman sebelumnya (`null` jika sudah habis)
- `GET /transactions/summary` â†’ `{ totalIncome, totalExpense, totalSavings, balance }` (angka rupiah, `0` bila kosong). `totalSavings = SUM(deposit) - SUM(withdraw)` dari seluruh entri menabung milik user; `balance = totalIncome - totalExpense - totalSavings`. Field `totalSavings` ditambahkan secara additive (mobile lama yang hanya membaca 3 field lama tetap bekerja); hapus target menghapus entri lewat FK cascade sehingga uang kembali ke `balance` tanpa membuat baris transaksi baru.
- `PATCH /transactions/:id` â†’ ubah sebagian/seluruh field yang valid, mengembalikan transaksi terbaru
- `DELETE /transactions/:id` â†’ menghapus transaksi (`204`)

### Menabung (`/savings`)

Semua data di-scope per `firebaseUid`. Target tidak ada atau milik user lain â†’ `404`; input tidak valid â†’ `400`; nominal maksimum sama dengan transaksi (`1000000000000`). Format tanggal `date: "YYYY-MM-DD"` (batas sama dengan transaksi); `note` 0â€“100 karakter setelah trim, boleh `''`.

- `GET /savings/targets` â†’ `{ items: [{ id, name, targetAmount, savedAmount, createdAt }] }`, diurutkan `createdAt DESC, id DESC`; `savedAmount = SUM(deposit) - SUM(withdraw)` entri target tersebut.
- `POST /savings/targets` â†’ body `{ id?: UUID, name: string 1â€“50 setelah trim, targetAmount: number bulat > 0 }`; `id` opsional dari client (idempoten): `201` baru, `200` replay milik sendiri (body diabaikan), `409 { "error": "Conflict", "code": "ID_CONFLICT" }` bila id milik user lain. Tanpa `id` â†’ `201` UUID otomatis.
- `PATCH /savings/targets/:id` â†’ ubah `name` dan/atau `targetAmount` (minimal satu field), mengembalikan target terbaru termasuk `savedAmount`.
- `DELETE /savings/targets/:id` â†’ `204`; menghapus target beserta seluruh entrinya (FK cascade), sehingga nominalnya kembali ke `balance` lewat penurunan `totalSavings`.
- `GET /savings/targets/:id/entries?limit=&cursor=` â†’ `{ items: [{ id, targetId, type, amount, note, date, createdAt }], nextCursor }`, urut `date DESC, created_at DESC, id DESC`, `limit` 1â€“100 (default 20), `cursor` Base64URL seperti `/transactions`.
- `POST /savings/targets/:id/entries` â†’ body `{ id?: UUID, type: "deposit"|"withdraw", amount: number bulat > 0, note?: string 0â€“100 (default ''), date: "YYYY-MM-DD" }`; mengembalikan **DTO entri saja** (`{ id, targetId, type, amount, note, date, createdAt }`). `id` opsional idempoten: `201` baru, `200` replay milik sendiri (body diabaikan, termasuk walau `savedAmount` sudah berubah), `409 ID_CONFLICT` bila id milik user lain. Target tidak ada/milik user lain â†’ `404`. Penarikan melebihi `savedAmount` â†’ `409 { "error": "Insufficient savings balance", "code": "INSUFFICIENT_SAVINGS" }`. Setoran boleh melebihi `targetAmount` dan tidak dibatasi saldo tersedia.
- `DELETE /savings/entries/:id` â†’ `204`; `404` bila entri tidak ada/milik user lain; `409 INSUFFICIENT_SAVINGS` bila menghapus `deposit` akan membuat `savedAmount` target negatif (menghapus `withdraw` selalu boleh).

**Konkurensi (READ COMMITTED, tanpa `saved_amount` & tanpa retry `40001`):** mutasi entri memakai satu transaksi non-interaktif (`sql.transaction(..., { isolationLevel: 'ReadCommitted' })` di produksi; runner injectable di test PGlite) berisi statement 1 `SELECT id FROM savings_targets WHERE id = $1 AND user_id = $2 FOR UPDATE`, lalu statement 2 `INSERT ... ON CONFLICT (id) DO NOTHING` (atau `DELETE`) yang **juga** memeriksa kepemilikan target dan `savedAmount` pada snapshot baru. Kunci target men serialization dua mutasi bersamaan; statement 2 melihat saldo setelah commit sebelumnya, sehingga `savedAmount` tidak pernah negatif dan idempotensi tetap terjaga.

**Kontrak error untuk antrean offline mobile:**

| Respons | Aksi antrean |
|---|---|
| network / `401` / `500` / `503` | `pending` + `break` (coba lagi) |
| `400` | `Gagal` (`bad_request`) + `continue` |
| `409 { code: "ID_CONFLICT" }` | `Gagal` (`conflict`) + `continue`; perbaiki dengan UUID baru |
| `409 INSUFFICIENT_SAVINGS` (POST entry maupun DELETE entry) | `Gagal` + `continue`, **jangan menahan antrean**; ubah nominal / hapus lalu buat ulang |
| `404` pada `DELETE` / `PATCH` | dianggap sukses (sudah terhapus) |
| `404` pada `POST /savings/targets/:id/entries` | bila target masih di antrean â†’ **tunggu + `continue`** (mobile mengirim `POST target` lebih dulu, tidak ada placeholder); bila target tidak ada di antrean â†’ `Gagal` dengan pesan "target sudah dihapus" |
| `200` replay | konfirmasi & hapus antrean |

**Catatan perilaku mobile (entri tabungan):**
- Entri tabungan **tidak bisa diubah di mobile**. Jika user ingin mengubah, alurnya: hapus entri lalu catat ulang.
- Tidak ada `PATCH /savings/entries/:id`.

## Deploy Vercel
`src/index.ts` mengekspor app Hono sebagai `export default app` (tanpa menjalankan server sendiri). Set environment variable `DATABASE_URL` dan `FIREBASE_PROJECT_ID` di pengaturan project Vercel. Semua import relatif memakai ekstensi `.js` agar aman saat dijalankan sebagai ESM.
