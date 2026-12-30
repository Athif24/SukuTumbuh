# sukuTumbuh-be

Bahasa Indonesia | [English](README.en.md)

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
Isi variabel di file `.env` (file `.env` tidak tersimpan di Git). Jangan menulis nilai asli ke `.env.example`. Nama variabel dari `.env.example`:

| Variabel | Kegunaan |
|---|---|
| `DATABASE_URL` | Connection string PostgreSQL Neon |
| `PORT` | Port server lokal (default 3000 bila tidak diisi) |
| `FIREBASE_PROJECT_ID` | Project ID Firebase untuk verifikasi ID token |
| `FIREBASE_CLIENT_EMAIL` | Email service account Firebase untuk membuat tautan reset sandi |
| `FIREBASE_PRIVATE_KEY` | Private key service account Firebase untuk membuat tautan reset sandi |
| `SMTP_USER` | Akun Gmail pengirim email Lupa sandi |
| `SMTP_PASS` | App Password Gmail untuk mengirim email Lupa sandi |

`FIREBASE_CLIENT_EMAIL`, `FIREBASE_PRIVATE_KEY`, `SMTP_USER`, dan `SMTP_PASS` diperlukan untuk fitur Lupa sandi.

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

## Migrasi database
Setelah `DATABASE_URL` diisi, jalankan migrasi:

```sh
npm run db:migrate
```

File migrasi berada di `drizzle/`. Gunakan `npm run db:generate` untuk membuat migrasi baru dari `src/db/schema.ts`; `npm run db:push` hanya untuk pengembangan lokal.

## Endpoint
Semua endpoint `/me`, `/transactions`, dan `/savings` memerlukan header `Authorization: Bearer <Firebase ID token>` (diverifikasi dengan public key Google, RS256, `iss`/`aud` sesuai `FIREBASE_PROJECT_ID`, toleransi jam 60 detik). Token tidak ada atau tidak valid → `401 { "error": "Unauthorized" }`.

- `GET /health` → `{ "status": "ok" }` (tanpa auth)
- `GET /me` → membuat profil dari klaim token bila belum ada, lalu mengembalikan `{ firebaseUid, email, name, createdAt }`
- `PATCH /me` → ubah `name` (string 1–100 karakter setelah trim), mengembalikan profil terbaru
- `DELETE /me` → menghapus profil di database (`204`) beserta seluruh transaksi milik user tersebut (FK cascade); penghapusan akun Firebase dilakukan di mobile

### Transaksi
Setiap transaksi hanya milik user yang terautentikasi; data user lain atau id yang tidak ada → `404`, input tidak valid → `400`.

- `POST /transactions` → membuat transaksi, otomatis membuat baris `users` bila belum ada. Body: `{ id?: UUID, type: "income"|"expense", amount: number bulat > 0 s.d. 1000000000000, description: string 1–100 setelah trim, date: "YYYY-MM-DD" }`. Field `id` opsional (UUID buatan client) membuat endpoint aman dikirim ulang untuk antrean offline: `id` baru → `201`; `id` sudah ada milik user yang sama → `200` dengan data tersimpan (body diabaikan, tidak menimpa); `id` milik user lain → `409 { "error": "Conflict" }` tanpa membocorkan data. Tanpa `id` → `201` dengan UUID otomatis seperti sebelumnya. Idempotensi memakai `INSERT ... ON CONFLICT (id) DO NOTHING RETURNING` lalu `SELECT`, sehingga aman untuk request bersamaan; tidak memerlukan migrasi karena `transactions.id` sudah `uuid PRIMARY KEY`.
- `GET /transactions?type=&limit=&cursor=` → `{ items, nextCursor }`, urut `date DESC, created_at DESC, id DESC`; `limit` 1–100 (default 20), `type` opsional (`income`/`expense`), `cursor` Base64URL dari `nextCursor` halaman sebelumnya (`null` jika sudah habis)
- `GET /transactions/summary` → `{ totalIncome, totalExpense, totalSavings, balance }` (angka rupiah, `0` bila kosong). `totalSavings = SUM(deposit) - SUM(withdraw)` dari seluruh entri menabung milik user; `balance = totalIncome - totalExpense - totalSavings`. Field `totalSavings` ditambahkan secara additive (mobile lama yang hanya membaca 3 field lama tetap bekerja); hapus target menghapus entri lewat FK cascade sehingga uang kembali ke `balance` tanpa membuat baris transaksi baru.
- `GET /transactions/statistics?month=YYYY-MM&today=YYYY-MM-DD` → statistik transaksi per user (mengembalikan total dan pembagi, bukan rata-rata, supaya mobile bisa menambahkan antrean offline). Wajib auth.
  - Query: `month` (`YYYY-MM`, wajib), `today` (`YYYY-MM-DD`, wajib, tanggal lokal HP).
  - Respons: `{ month, today, firstTransactionDate, selected, weekDivisor, threeMonths, topExpenses }`.
    - `firstTransactionDate`: `MIN(date)` transaksi milik user (income/expense) dengan `date <= today`, atau `null` jika belum ada; tidak dibatasi bulan terpilih.
    - `selected`: `{ from, to, totalIncome, totalExpense }`. `from` = awal bulan terpilih. `to` = `today` bila bulan terpilih adalah bulan berjalan, selain itu akhir bulan terpilih. Hanya menghitung transaksi dengan `date <= to` (transaksi setelah `today` tidak dihitung; tabungan tidak dihitung).
    - `weekDivisor`: bulan berjalan = `min(4, ceil(tanggal today / 7))`; bulan lampau = `4`.
    - `threeMonths`: `{ from, to, totalIncome, totalExpense, divisor }` untuk bulan terpilih dan 2 bulan sebelumnya. `from` tetap awal bulan (`terpilih - 2`), `to` sama dengan `selected.to`. `divisor` = selisih bulan dari bulan `firstTransactionDate` ke bulan terpilih + 1, dibatasi 1..3; jika `firstTransactionDate` null atau bulan terpilih lebih awal dari bulan transaksi pertama, hasilnya `1`.
    - `topExpenses`: maksimal 3 pengeluaran terbesar di `selected` (`id`, `description`, `amount`, `date`), urutan stabil `amount DESC, date DESC, created_at DESC, id DESC`.
  - Error: `400` bila query tidak valid atau bulan `month` setelah bulan `today`; `401` bila token tidak ada/tidak valid. Tanpa data -> total `0`, `topExpenses` `[]`.
- `PATCH /transactions/:id` → ubah sebagian/seluruh field yang valid, mengembalikan transaksi terbaru
- `DELETE /transactions/:id` → menghapus transaksi (`204`)

### Menabung (`/savings`)

Semua data di-scope per `firebaseUid`. Target tidak ada atau milik user lain → `404`; input tidak valid → `400`; nominal maksimum sama dengan transaksi (`1000000000000`). Format tanggal `date: "YYYY-MM-DD"` (batas sama dengan transaksi); `note` 0–100 karakter setelah trim, boleh `''`.

- `GET /savings/targets` → `{ items: [{ id, name, targetAmount, savedAmount, createdAt }] }`, diurutkan `createdAt DESC, id DESC`; `savedAmount = SUM(deposit) - SUM(withdraw)` entri target tersebut.
- `POST /savings/targets` → body `{ id?: UUID, name: string 1–50 setelah trim, targetAmount: number bulat > 0 }`; `id` opsional dari client (idempoten): `201` baru, `200` replay milik sendiri (body diabaikan), `409 { "error": "Conflict", "code": "ID_CONFLICT" }` bila id milik user lain. Tanpa `id` → `201` UUID otomatis.
- `PATCH /savings/targets/:id` → ubah `name` dan/atau `targetAmount` (minimal satu field), mengembalikan target terbaru termasuk `savedAmount`.
- `DELETE /savings/targets/:id` → `204`; menghapus target beserta seluruh entrinya (FK cascade), sehingga nominalnya kembali ke `balance` lewat penurunan `totalSavings`.
- `GET /savings/targets/:id/entries?limit=&cursor=` → `{ items: [{ id, targetId, type, amount, note, date, createdAt }], nextCursor }`, urut `date DESC, created_at DESC, id DESC`, `limit` 1–100 (default 20), `cursor` Base64URL seperti `/transactions`.
- `POST /savings/targets/:id/entries` → body `{ id?: UUID, type: "deposit"|"withdraw", amount: number bulat > 0, note?: string 0–100 (default ''), date: "YYYY-MM-DD" }`; mengembalikan **DTO entri saja** (`{ id, targetId, type, amount, note, date, createdAt }`). `id` opsional idempoten: `201` baru, `200` replay milik sendiri (body diabaikan, termasuk walau `savedAmount` sudah berubah), `409 ID_CONFLICT` bila id milik user lain. Target tidak ada/milik user lain → `404`. Penarikan melebihi `savedAmount` → `409 { "error": "Insufficient savings balance", "code": "INSUFFICIENT_SAVINGS" }`. Setoran boleh melebihi `targetAmount` dan tidak dibatasi saldo tersedia.
- `DELETE /savings/entries/:id` → `204`; `404` bila entri tidak ada/milik user lain; `409 INSUFFICIENT_SAVINGS` bila menghapus `deposit` akan membuat `savedAmount` target negatif (menghapus `withdraw` selalu boleh).

**Konkurensi (READ COMMITTED, tanpa `saved_amount` & tanpa retry `40001`):** mutasi entri memakai satu transaksi non-interaktif (`sql.transaction(..., { isolationLevel: 'ReadCommitted' })` di produksi; runner injectable di test PGlite) berisi statement 1 `SELECT id FROM savings_targets WHERE id = $1 AND user_id = $2 FOR UPDATE`, lalu statement 2 `INSERT ... ON CONFLICT (id) DO NOTHING` (atau `DELETE`) yang **juga** memeriksa kepemilikan target dan `savedAmount` pada snapshot baru. Kunci target menserialkan dua mutasi bersamaan; statement 2 melihat saldo setelah commit sebelumnya, sehingga `savedAmount` tidak pernah negatif dan idempotensi tetap terjaga.

**Kontrak error untuk antrean offline mobile:**

| Respons | Aksi antrean |
|---|---|
| network / `401` / `500` / `503` | `pending` + `break` (coba lagi) |
| `400` | `Gagal` (`bad_request`) + `continue` |
| `409 { code: "ID_CONFLICT" }` | `Gagal` (`conflict`) + `continue`; perbaiki dengan UUID baru |
| `409 INSUFFICIENT_SAVINGS` (POST entry maupun DELETE entry) | `Gagal` + `continue`, **jangan menahan antrean**; ubah nominal / hapus lalu buat ulang |
| `404` pada `DELETE` / `PATCH` | dianggap sukses (sudah terhapus) |
| `404` pada `POST /savings/targets/:id/entries` | bila target masih di antrean → **tunggu + `continue`** (mobile mengirim `POST target` lebih dulu, tidak ada placeholder); bila target tidak ada di antrean → `Gagal` dengan pesan "target sudah dihapus" |
| `200` replay | konfirmasi & hapus antrean |

**Catatan perilaku mobile (entri tabungan):**
- Entri tabungan **tidak bisa diubah di mobile**. Jika user ingin mengubah, alurnya: hapus entri lalu catat ulang.
- Tidak ada `PATCH /savings/entries/:id`.

## Deploy Vercel
`src/index.ts` mengekspor app Hono sebagai `export default app` (tanpa menjalankan server sendiri). Set environment variable `DATABASE_URL`, `FIREBASE_PROJECT_ID`, `FIREBASE_CLIENT_EMAIL`, `FIREBASE_PRIVATE_KEY`, `SMTP_USER`, dan `SMTP_PASS` di pengaturan project Vercel. Semua import relatif memakai ekstensi `.js` agar aman saat dijalankan sebagai ESM.

## Catatan dependensi
`jwks-rsa` di-override ke `^3.2.2` di `package.json` (bagian `overrides`). **Jangan dilepas**: versi 4 gagal di Vercel dengan `ERR_REQUIRE_ESM` karena tidak kompatibel dengan `firebase-admin` yang memakai CJS.

## Email Lupa sandi
`POST /api/auth/forgot-password` mengirim tautan atur ulang kata sandi lewat Gmail SMTP (`smtp.gmail.com`, port `465`, `secure: true`) dengan `SMTP_USER` dan `SMTP_PASS`; tautan dibuat oleh `firebase-admin` (`generatePasswordResetLink`) memakai `FIREBASE_CLIENT_EMAIL`, `FIREBASE_PRIVATE_KEY`, dan `FIREBASE_PROJECT_ID`.

Rate limit disimpan di Neon pada tabel `password_reset_attempts` (cooldown 60 detik per email, batas 5 permintaan per jam per email, 10 per jam per IP, 100 per hari global); bila terkena batas, respons `429` dengan header `Retry-After`. Respons sukses bersifat netral: `Jika email terdaftar, tautan sudah dikirim. Cek Kotak Masuk, lalu folder Spam.` Email bisa masuk **Spam**, jadi periksa juga folder tersebut.
