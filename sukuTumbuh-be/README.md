# sukutumbuh-be

Backend SukuTumbuh menggunakan HonoJS + TypeScript, Neon (PostgreSQL), Drizzle ORM, dan Zod. Target deployment: Vercel.

## Persyaratan
- Node.js >= 18.14.1
- Akun Neon (PostgreSQL) dengan connection string `DATABASE_URL`

## Setup lokal
```sh
npm install
cp .env.example .env
```
Isi `DATABASE_URL` di file `.env` (file `.env` tidak tersimpan di Git). Jangan menulis nilai asli ke `.env.example`.

## Script
| Perintah | Fungsi |
|---|---|
| `npm run dev` | Menjalankan server lokal dengan `tsx watch` (`src/dev.ts`), default port 3000 |
| `npm run typecheck` | Menjalankan `tsc --noEmit` |
| `npm run db:generate` | Generate file migrasi dari `src/db/schema.ts` |
| `npm run db:migrate` | Menjalankan migrasi ke database |
| `npm run db:push` | Push skema langsung ke database (untuk pengembangan lokal) |

`drizzle.config.ts` memuat `.env` otomatis melalui `import 'dotenv/config'`.

## Endpoint
- `GET /health` → `{ "status": "ok" }`

## Deploy Vercel
`src/index.ts` mengekspor app Hono sebagai `export default app` (tanpa menjalankan server sendiri). Set environment variable `DATABASE_URL` di pengaturan project Vercel.
