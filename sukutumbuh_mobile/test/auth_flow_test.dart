import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:sukutumbuh_mobile/features/auth/data/auth_error_messages.dart';
import 'package:sukutumbuh_mobile/features/auth/data/auth_gateway.dart';
import 'package:sukutumbuh_mobile/features/auth/providers/auth_providers.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_button.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_text_field.dart';

import 'fakes.dart';
import 'widget_test.dart';

Finder field(String label) => find.descendant(
      of: find.byWidgetPredicate(
        (widget) => widget is AppTextField && widget.label == label,
      ),
      matching: find.byType(EditableText),
    ).last;

String location(WidgetTester tester) =>
    (tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig
            as GoRouter)
        .state
        .matchedLocation;

ProviderContainer containerOf(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));

void main() {
  late FakeAuthGateway auth;
  late FakeProfileApi api;
  late FakeTransactionsApi txApi;

  setUp(() {
    auth = FakeAuthGateway();
    api = FakeProfileApi(auth);
    txApi = FakeTransactionsApi(auth);
  });

  tearDown(() async {
    auth.dispose();
    await Future<void>.delayed(Duration.zero);
  });

  Widget buildResetApp(FakePasswordResetApi resetApi) =>
      buildTestApp(auth, api, txApi, null, null, null, null, resetApi);

  group('Revisi 1 — alur Daftar tidak terikat widget & profil dimuat ulang',
      () {
    testWidgets('Urutan daftar selesai dan Beranda menampilkan nama terbaru',
        (tester) async {
      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await settle(tester);
      await tester.tap(find.text('Belum punya akun? Daftar'));
      await settle(tester);

      await tester.enterText(field('Nama'), 'Dewi');
      await tester.enterText(field('Email'), 'dewi@example.com');
      await tester.enterText(field('Kata sandi'), 'rahasia123');
      await scrollUntilFound(tester, field('Ulangi kata sandi'));
      await tester.enterText(field('Ulangi kata sandi'), 'rahasia123');

      // Menahan PATCH /me agar status "registering" benar-benar teruji:
      // meski akun Firebase sudah dibuat dan auth state berubah, router
      // tetap di /register sampai seluruh urutan + reload profil selesai.
      api.patchNameGate = Completer<void>();
      await tester.tap(find.widgetWithText(AppButton, 'Buat akun'));
      await settle(tester);

      expect(location(tester), '/register');
      expect(find.byType(AppButton), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      expect(api.calls, ['GET /me', 'PATCH /me:Dewi']);

      api.patchNameGate!.complete();
      await settle(tester);

      expect(location(tester), '/');
      expect(find.text('Saldo tersedia'), findsOneWidget);
      expect(auth.calls, ['register']);
      expect(auth.currentFakeUser!.calls, [
        'updateDisplayName:Dewi',
        'getIdToken(force)',
      ]);
      expect(api.calls, [
        'GET /me',
        'PATCH /me:Dewi',
        'GET /me',
      ]);
    });
  });

  group('Revisi 2 — Hapus Akun tanpa GET /me setelah DELETE /me', () {
    Future<void> openDeleteDialog(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
      await tester.pumpAndSettle();
      await scrollUntilFound(tester, find.text('Hapus akun'));
      await tester.tap(find.text('Hapus akun'));
      await settle(tester);
      await tester.enterText(find.byType(TextFormField).last, 'rahasia123');
      await tester.tap(find.widgetWithText(AppButton, 'Hapus Akun').last);
      await settle(tester);
    }

    testWidgets('DELETE /me gagal dihapus dari Firebase -> pesan jelas, tanpa GET /me',
        (tester) async {
      await auth.signInAs('uid-1', name: 'Andi');
      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await settle(tester);

      auth.currentFakeUser!
        ..deleteShouldFail = true
        ..deleteFailureCode = 'network-request-failed';
      api.calls.clear();

      await openDeleteDialog(tester);

      expect(api.calls, ['DELETE /me']);
      expect(
        find.textContaining(
          'Profil di server sudah dihapus, tetapi akun Firebase gagal dihapus',
        ),
        findsOneWidget,
      );
      expect(location(tester), '/profile');
    });

    testWidgets('requires-recent-login -> pesan jelas, tanpa GET /me',
        (tester) async {
      await auth.signInAs('uid-1', name: 'Andi');
      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await settle(tester);

      auth.currentFakeUser!
        ..deleteShouldFail = true
        ..deleteFailureCode = 'requires-recent-login';
      api.calls.clear();

      await openDeleteDialog(tester);

      expect(api.calls, ['DELETE /me']);
      expect(
        find.textContaining('sesi Anda terlalu lama'),
        findsOneWidget,
      );
    });

    testWidgets('Hapus akun berhasil -> langsung ke /login tanpa GET /me',
        (tester) async {
      await auth.signInAs('uid-1', name: 'Andi');
      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await settle(tester);
      api.calls.clear();
      final user = auth.currentFakeUser!;

      await openDeleteDialog(tester);

      expect(api.calls, ['DELETE /me']);
      expect(auth.calls, contains('reauthenticate'));
      expect(user.calls, contains('delete'));
      expect(location(tester), '/login');
    });
  });

  group('Revisi 3 — profil dimuat ulang saat akun berganti', () {
    testWidgets('Data pengguna lama tidak ditampilkan setelah ganti akun',
        (tester) async {
      await auth.signInAs('uid-1', name: 'Andi');
      txApi.seed('uid-1', [
        TransactionItem(
          id: 'old-1',
          type: TransactionType.expense,
          amount: 12000,
          description: 'Kopi lama',
          date: '2026-12-24',
          createdAt: DateTime(2026, 12, 24),
        ),
      ]);
      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await settle(tester);
      await scrollUntilFound(tester, find.text('Kopi lama'));
      expect(find.text('Kopi lama'), findsOneWidget);

      txApi.seed('uid-2', [
        TransactionItem(
          id: 'new-1',
          type: TransactionType.income,
          amount: 50000,
          description: 'Teh baru',
          date: '2026-12-25',
          createdAt: DateTime(2026, 12, 25),
        ),
      ]);
      api.calls.clear();
      await auth.signInAs('uid-2', name: 'Budi');

      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('Kopi lama'), findsNothing);

      await settle(tester);
      await scrollUntilFound(tester, find.text('Teh baru'));
      expect(find.text('Teh baru'), findsOneWidget);
      expect(api.calls, ['GET /me']);
    });
  });

  group('Validasi, error Indonesia, dan loading', () {
    testWidgets('Validasi form Masuk menampilkan pesan Indonesia',
        (tester) async {
      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await settle(tester);
      await tester.tap(find.widgetWithText(AppButton, 'Masuk'));
      await settle(tester);

      expect(find.text('Email wajib diisi'), findsOneWidget);
      expect(find.text('Sandi wajib diisi'), findsOneWidget);

      await tester.enterText(field('Email'), 'bukan-email');
      await tester.enterText(field('Sandi'), '123');
      await tester.tap(find.widgetWithText(AppButton, 'Masuk'));
      await settle(tester);

      expect(find.text('Format email tidak valid'), findsOneWidget);
      expect(find.text('Sandi wajib diisi'), findsNothing);
    });

    testWidgets('Error login ditampilkan dalam Bahasa Indonesia',
        (tester) async {
      auth.signInErrorCode = 'wrong-password';
      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await settle(tester);

      await tester.enterText(field('Email'), 'andi@example.com');
      await tester.enterText(field('Sandi'), 'salah123');
      await tester.tap(find.widgetWithText(AppButton, 'Masuk'));
      await settle(tester);

      expect(find.text('Email atau sandi salah'), findsOneWidget);
      expect(location(tester), '/login');
    });

    testWidgets('Lupa Sandi memanggil backend & kotak sukses persis dari aplikasi',
        (tester) async {
      final resetApi = FakePasswordResetApi();
      await tester.pumpWidget(
        buildResetApp(resetApi),
      );
      await settle(tester);
      await tester.tap(find.text('Lupa sandi?'));
      await settle(tester);

      await tester.enterText(field('Email'), 'tidakada@example.com');
      await scrollUntilFound(
        tester,
        find.widgetWithText(AppButton, 'Kirim tautan'),
      );
      await tester.tap(find.widgetWithText(AppButton, 'Kirim tautan'));
      await settle(tester);

      final expectedMessage = passwordResetSuccessMessage('tidakada@example.com');
      expect(
        expectedMessage,
        'Jika tidakada@example.com terdaftar, tautan sudah dikirim. Cek Kotak Masuk dan folder Spam. Kalau ada di Spam, tandai "Bukan spam".',
      );
      expect(find.text(expectedMessage), findsOneWidget);
      expect(
        resetApi.calls,
        ['POST /api/auth/forgot-password:tidakada@example.com'],
      );
      expect(auth.calls, isEmpty);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // Pesan sukses memakai email yang dikirim dan tidak berubah saat field diedit.
      await tester.enterText(field('Email'), 'lain@example.com');
      await settle(tester);
      expect(find.text(expectedMessage), findsOneWidget);
      expect(
        find.text(passwordResetSuccessMessage('lain@example.com')),
        findsNothing,
      );
    });

    testWidgets('Cooldown Lupa Sandi bertahan lintas navigasi & tombol nonaktif',
        (tester) async {
      final resetApi = FakePasswordResetApi();
      await tester.pumpWidget(
        buildResetApp(resetApi),
      );
      await settle(tester);
      await tester.tap(find.text('Lupa sandi?'));
      await settle(tester);

      await tester.enterText(field('Email'), 'andi@example.com');
      await scrollUntilFound(
        tester,
        find.widgetWithText(AppButton, 'Kirim tautan'),
      );
      await tester.tap(find.widgetWithText(AppButton, 'Kirim tautan'));
      await settle(tester);

      Finder cooldownButton() => find.byWidgetPredicate(
            (widget) =>
                widget is AppButton &&
                widget.label.startsWith('Kirim ulang ('),
          );
      expect(cooldownButton(), findsOneWidget);
      final firstButton = tester.widget<AppButton>(cooldownButton());
      expect(firstButton.onPressed, isNull);
      expect(firstButton.isLoading, isFalse);

      // Keluar ke Login lalu masuk lagi ke Lupa sandi: cooldown tetap aktif
      // karena disimpan di ProviderScope (non-autoDispose), bukan di widget.
      await tester.tap(find.text('Kembali ke Masuk'));
      await settleRoute(tester);
      expect(location(tester), '/login');
      await tester.tap(find.text('Lupa sandi?'));
      await settleRoute(tester);

      expect(cooldownButton(), findsOneWidget);
      final reopenedButton = tester.widget<AppButton>(cooldownButton());
      expect(reopenedButton.onPressed, isNull);
      expect(reopenedButton.isLoading, isFalse);
      await tester.tap(cooldownButton());
      await settle(tester);
      expect(resetApi.calls, hasLength(1));

      // Setelah masa tunggu habis, tombol aktif kembali dan bisa mengirim lagi.
      // `DateTime.now()` memakai waktu nyata (bukan fake clock flutter_test),
      // jadi masa tunggu disimulasikan lewat state provider.
      containerOf(tester)
          .read(passwordResetCooldownProvider.notifier)
          .setUntil(DateTime.now().subtract(const Duration(seconds: 1)));
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      final idleButton = tester.widget<AppButton>(
        find.widgetWithText(AppButton, 'Kirim tautan'),
      );
      expect(idleButton.onPressed, isNotNull);
      await tester.enterText(field('Email'), 'andi@example.com');
      await scrollUntilFound(
        tester,
        find.widgetWithText(AppButton, 'Kirim tautan'),
      );
      await tester.tap(find.widgetWithText(AppButton, 'Kirim tautan'));
      await settle(tester);
      expect(resetApi.calls, hasLength(2));
    });

    testWidgets('429 dengan retryAfter mengaktifkan cooldown & pesan error',
        (tester) async {
      final resetApi = FakePasswordResetApi()
        ..failure = const BackendFailure(
          429,
          null,
          'Terlalu banyak permintaan. Silakan coba lagi nanti.',
          42,
        );
      await tester.pumpWidget(
        buildResetApp(resetApi),
      );
      await settle(tester);
      await tester.tap(find.text('Lupa sandi?'));
      await settle(tester);

      await tester.enterText(field('Email'), 'andi@example.com');
      await scrollUntilFound(
        tester,
        find.widgetWithText(AppButton, 'Kirim tautan'),
      );
      await tester.tap(find.widgetWithText(AppButton, 'Kirim tautan'));
      await settle(tester);

      expect(
        find.text('Terlalu banyak permintaan. Tunggu sebentar lalu coba lagi'),
        findsOneWidget,
      );
      expect(
        find.text(passwordResetSuccessMessage('andi@example.com')),
        findsNothing,
      );
      final button = tester.widget<AppButton>(
        find.widgetWithText(AppButton, 'Kirim ulang (42)'),
      );
      expect(button.onPressed, isNull);
      expect(button.isLoading, isFalse);
    });

    testWidgets('Error 500 tidak mengaktifkan cooldown', (tester) async {
      final resetApi = FakePasswordResetApi()
        ..failure = const BackendFailure(500, null, 'Internal Server Error');
      await tester.pumpWidget(
        buildResetApp(resetApi),
      );
      await settle(tester);
      await tester.tap(find.text('Lupa sandi?'));
      await settle(tester);

      await tester.enterText(field('Email'), 'andi@example.com');
      await scrollUntilFound(
        tester,
        find.widgetWithText(AppButton, 'Kirim tautan'),
      );
      await tester.tap(find.widgetWithText(AppButton, 'Kirim tautan'));
      await settle(tester);

      expect(
        find.text('Gagal menghubungi server. Coba lagi nanti'),
        findsOneWidget,
      );
      final button = tester.widget<AppButton>(
        find.widgetWithText(AppButton, 'Kirim tautan'),
      );
      expect(button.onPressed, isNotNull);
      expect(button.isLoading, isFalse);
    });

    testWidgets('Login -> Lupa sandi -> back (icon & system) kembali ke Login',
        (tester) async {
      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await settle(tester);
      await tester.tap(find.text('Lupa sandi?'));
      await settle(tester);
      expect(location(tester), '/forgot-password');
      expect(find.byTooltip('Kembali'), findsOneWidget);

      await tester.tap(find.byTooltip('Kembali'));
      await settle(tester);
      expect(location(tester), '/login');

      await tester.tap(find.text('Lupa sandi?'));
      await settle(tester);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(location(tester), '/login');
    });

    testWidgets('Login -> Daftar -> back (icon & system) kembali ke Login',
        (tester) async {
      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await settle(tester);
      await tester.tap(find.text('Belum punya akun? Daftar'));
      await settle(tester);
      expect(location(tester), '/register');
      expect(find.byTooltip('Kembali'), findsOneWidget);

      await tester.tap(find.byTooltip('Kembali'));
      await settle(tester);
      expect(location(tester), '/login');

      await tester.tap(find.text('Belum punya akun? Daftar'));
      await settle(tester);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(location(tester), '/login');
    });

    testWidgets('Ubah nama di Profil memperbarui DB dan klaim Firebase',
        (tester) async {
      await auth.signInAs('uid-1', name: 'Andi');
      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await settle(tester);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
      await tester.pumpAndSettle();

      await scrollUntilFound(tester, find.text('Ubah nama'));
      await tester.tap(find.text('Ubah nama'));
      await tester.pumpAndSettle();
      await tester.enterText(field('Nama'), 'Andi Baru');
      await tester.tap(find.widgetWithText(AppButton, 'Simpan'));
      await tester.pumpAndSettle();

      expect(api.calls, contains('PATCH /me:Andi Baru'));
      expect(auth.currentFakeUser!.calls, contains('updateDisplayName:Andi Baru'));
      expect(auth.currentFakeUser!.calls, contains('getIdToken(force)'));
      await scrollUntilFound(tester, find.text('Nama berhasil diperbarui'));
      expect(find.text('Nama berhasil diperbarui'), findsOneWidget);
    });
  });
}
