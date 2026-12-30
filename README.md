# SukuTumbuh

Bahasa Indonesia | [English](README.en.md)

SukuTumbuh adalah aplikasi pencatat keuangan pribadi untuk Android. Data utama disimpan di server; di HP hanya ada cache dan antrean catatan offline yang disinkronkan saat online.

## Fitur

- Catat pemasukan dan pengeluaran, lihat riwayat dengan filter dan halaman, serta ubah atau hapus catatan.
- Statistik bulanan: total pemasukan dan pengeluaran, rata-rata, serta pengeluaran terbesar.
- Target menabung dengan setoran dan penarikan; saldo tabungan ikut dihitung ke saldo keseluruhan.
- Mode offline: antrean catatan dan cache tersimpan di SQLite (`sqflite`), otomatis disinkronkan saat koneksi kembali.
- Pengingat harian untuk mencatat pengeluaran dan pemasukan.
- Akun: daftar, `Masuk`, dan `Lupa sandi?` untuk mengatur ulang kata sandi lewat email.
- Profil: ubah nama, `Ubah kata sandi`, `Hapus akun`, dan `Cek Pembaruan` untuk pembaruan dalam aplikasi.

## Teknologi

- Mobile: Flutter/Dart, Riverpod, GoRouter, Dio, Firebase Auth, sqflite, flutter_local_notifications.
- Backend: Node.js, Hono, TypeScript, Drizzle ORM, Neon (PostgreSQL), Zod, jose, firebase-admin, nodemailer; deploy di Vercel.

## Struktur monorepo

```text
.
├── sukutumbuh_mobile/   # Aplikasi Flutter (Android)
└── sukuTumbuh-be/       # Backend API (Hono + TypeScript)
```

## Memasang APK

1. Buka halaman [GitHub Releases](https://github.com/Athif24/SukuTumbuh/releases) dan unduh APK terbaru (`sukutumbuh-X.Y.Z.apk`).
2. Buka file APK. Android akan meminta izin **Install unknown apps** untuk aplikasi yang Anda pakai mengunduh (misalnya browser). Izinkan aplikasi tersebut, lalu pasang APK-nya. Tombol pada layar izin dan pemasang adalah tombol Android dan mengikuti bahasa HP.
3. Setelah terpasang, pembaruan berikutnya bisa dilakukan langsung dari dalam aplikasi lewat `Profil` → `Cek Pembaruan`. Saat diminta, berikan izin pemasangan dari aplikasi ini.

## Dokumentasi

- [README mobile](sukutumbuh_mobile/README.md)
- [README backend](sukuTumbuh-be/README.md)
