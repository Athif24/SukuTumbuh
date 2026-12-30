# SukuTumbuh

[Bahasa Indonesia](README.md) | English

SukuTumbuh is a personal finance tracking app for Android. The main data is stored on the server; the device only keeps a cache and a queue of offline entries that sync when online.

## Features

- Record income and expenses, browse history with filters and pagination, and edit or delete entries.
- Monthly statistics: total income and expenses, averages, and top expenses.
- Savings targets with deposits and withdrawals; saved amounts are included in the overall balance.
- Offline mode: queued entries and cache are stored in SQLite (`sqflite`) and sync automatically when the connection returns.
- Daily reminders to record expenses and income.
- Account: sign up, `Masuk` (Sign in), and `Lupa sandi?` (Forgot password?) to reset the password via email.
- Profile: edit name, `Ubah kata sandi` (Change password), `Hapus akun` (Delete account), and `Cek Pembaruan` (Check for Updates) for in-app updates.

## Technologies

- Mobile: Flutter/Dart, Riverpod, GoRouter, Dio, Firebase Auth, sqflite, flutter_local_notifications.
- Backend: Node.js, Hono, TypeScript, Drizzle ORM, Neon (PostgreSQL), Zod, jose, firebase-admin, nodemailer; deployed on Vercel.

## Monorepo structure

```text
.
├── sukutumbuh_mobile/   # Flutter app (Android)
└── sukuTumbuh-be/       # Backend API (Hono + TypeScript)
```

## Installing the APK

1. Open the [GitHub Releases](https://github.com/Athif24/SukuTumbuh/releases) page and download the latest APK (`sukutumbuh-X.Y.Z.apk`).
2. Open the APK. Android will ask for the **Install unknown apps** permission for the app you used to download it (for example, your browser). Allow that app, then install the APK. The buttons on the permission screen and the installer are Android buttons and follow the device language.
3. Once installed, later updates can be installed from inside the app via `Profil` (Profile) → `Cek Pembaruan` (Check for Updates). When prompted, allow installation from this app.

## Documentation

- [Mobile README](sukutumbuh_mobile/README.en.md)
- [Backend README](sukuTumbuh-be/README.en.md)
