# sukutumbuh_mobile

Bahasa Indonesia | [English](README.en.md)

Aplikasi Flutter SukuTumbuh untuk Android.

## Prasyarat

- Flutter `3.41.9` (lihat `pubspec.yaml` untuk versi SDK dan dependensi).
- Android SDK serta perangkat atau emulator Android untuk build APK.
- Firebase sudah dikonfigurasi di repo (`firebase_options.dart`, `android/app/google-services.json`).

## Menjalankan

```sh
flutter pub get
flutter run
```

Untuk mengarahkan aplikasi ke backend lain, gunakan `--dart-define` **tanpa `/` di ujung**:

```sh
flutter run --dart-define=API_BASE_URL=https://suku-tumbuh.vercel.app
```

`API_BASE_URL` dibaca di `lib/core/network/dio_client.dart`. Bila tidak diisi, default-nya `https://suku-tumbuh.vercel.app`. Jangan menambahkan `/` di akhir karena URL endpoint digabung langsung dengan `baseUrl`.

## Test dan analisis

```sh
flutter test
flutter analyze
```

## Signing release

Build release memerlukan `android/key.properties` (diabaikan Git). Isi dengan **contoh nilai palsu** berikut sebagai template, lalu ganti dengan kunci Anda sendiri:

```properties
storeFile=C:/keystore/sukutumbuh.jks
storePassword=dummy_store_password
keyAlias=dummy_key_alias
keyPassword=dummy_key_password
```

- `storeFile` diresolve dari folder `sukutumbuh_mobile/android/app/` bila memakai path relatif; contoh di atas memakai path absolut di luar repo.
- File `.jks` **disimpan di luar repo** (`.gitignore` mengabaikan `key.properties`, `*.keystore`, dan `*.jks`) dan **wajib dicadangkan**. Bila file atau kata sandinya hilang, APK pembaruan tidak dapat ditandatangani dengan kunci yang sama seperti aplikasi yang sudah terpasang.
- Debug, test, dan `flutter run` tetap berjalan tanpa `key.properties`; validasi signing hanya dijalankan saat task `*Release`.

## Membuat rilis

1. Naikkan `version: X.Y.Z+N` di `pubspec.yaml`. **Kedua bagian harus naik**: `X.Y.Z` (`versionName`) dan `N` (`versionCode`). Commit dan push perubahan ini ke `master` terlebih dahulu.
2. Dari `master` yang sudah diperbarui itu, pastikan `android/key.properties` dan file `.jks` sudah tersedia, lalu build APK-nya:

   ```sh
   flutter build apk --release
   ```

3. Ganti nama `build/app/outputs/flutter-apk/app-release.apk` menjadi `sukutumbuh-X.Y.Z.apk`.
4. Dari branch `master`, buat rilis GitHub bertag `vX.Y.Z`, unggah APK tersebut, dan **jangan tandai sebagai pre-release** (aplikasi membaca `/releases/latest`, sehingga pre-release tidak terdeteksi).

## Catatan pembaruan dalam aplikasi

- Isi catatan rilis (body rilis GitHub) tampil di dialog `Pembaruan tersedia` (Update available) sebelum mengunduh; bila kosong, tampil teks `Perbaikan dan peningkatan.`.
- Menambahkan `[FORCE]` di catatan rilis mewajibkan update: tombol `Nanti Saja` (Not now) disembunyikan, tombol Back tidak bisa menutup dialog, dan tag `[FORCE]` dihapus dari teks yang tampil.
- `[FORCE]` **hanya dibaca dari rilis terbaru** (`/releases/latest`), bukan dari rilis lama.
- Perubahan pada rilis (termasuk catatan atau penanda `[FORCE]`) bisa tertunda sekitar 1 menit sebelum terlihat oleh aplikasi.

## Peringatan pemasangan saat pengembangan

`flutter install` dapat meng-uninstall aplikasi lama lebih dulu, sehingga data lokal di HP bisa hilang. Gunakan opsi `-r` agar data tetap tersimpan:

```sh
adb install -r build/app/outputs/flutter-apk/app-release.apk
```
