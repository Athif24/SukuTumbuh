
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:sukutumbuh_mobile/features/auth/screens/login_screen.dart';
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

  testWidgets('nama tampil di Profil bila profil sudah dimuat', (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(buildTestApp(auth, api, txApi));
    await settle(tester);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
    await settle(tester);

    expect(location(tester), '/profile');
    expect(find.text('Andi'), findsOneWidget);
  });

  testWidgets('Profil tanpa icon back; system back kembali ke Beranda',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(buildTestApp(auth, api, txApi));
    await settle(tester);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
    await tester.pumpAndSettle();
    expect(location(tester), '/profile');
    expect(find.byTooltip('Kembali'), findsNothing);

    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(location(tester), '/');

    // Beranda -> Profil -> tab lain -> Beranda
    await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
    await tester.pumpAndSettle();
    expect(location(tester), '/profile');
    await tester.tap(find.text('Riwayat'));
    await tester.pumpAndSettle();
    expect(location(tester), '/riwayat');
    await tester.tap(find.text('Beranda'));
    await tester.pumpAndSettle();
    expect(location(tester), '/');
  });

  testWidgets('ubah nama gagal: nama lama tetap tampil dan pesan gagal muncul',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(buildTestApp(auth, api, txApi));
    await settle(tester);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
    await settle(tester);
    expect(find.text('Andi'), findsOneWidget);

    api.patchNameErrorCode = '500';
    await tester.tap(find.widgetWithText(OutlinedButton, 'Ubah nama'));
    await settle(tester);
    await tester.enterText(field('Nama'), 'Andi Baru');
    await tester.tap(find.widgetWithText(AppButton, 'Simpan'));
    await settle(tester);

    // Dialog tetap terbuka menampilkan error; nama lama tetap di layar profil.
    expect(find.text('Gagal menghubungi server. Coba lagi nanti'), findsOneWidget);
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(find.text('Andi'), findsOneWidget);
    expect(find.text('Andi Baru'), findsNothing);
  });

  group('Konfirmasi Keluar', () {
    FakeConnectivityGateway? connectivity;

    tearDown(() => connectivity?.dispose());

    Future<void> openProfile(
      WidgetTester tester, {
      FakeOfflineStore? store,
      bool connected = true,
    }) async {
      connectivity = FakeConnectivityGateway(connected: connected);
      await auth.signInAs('uid-1', name: 'Andi');
      await tester.pumpWidget(buildTestApp(auth, api, txApi, store, connectivity));
      await settle(tester);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
      await settleRoute(tester);
    }

    Finder dialogKeluarButton() => find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, 'Keluar'),
        );

    Future<void> tapKeluar(WidgetTester tester) async {
      await scrollUntilFound(
        tester,
        find.widgetWithText(AppButton, 'Keluar'),
      );
      await tester.tap(find.widgetWithText(AppButton, 'Keluar'));
      await settle(tester);
    }

    testWidgets('Batal menutup dialog tanpa sign out', (tester) async {
      await openProfile(tester);

      await tapKeluar(tester);

      expect(find.text('Keluar?'), findsOneWidget);
      expect(find.text('Kamu yakin ingin keluar dari akun ini?'), findsOneWidget);
      expect(find.text('Batal'), findsOneWidget);
      expect(dialogKeluarButton(), findsOneWidget);

      await tester.tap(find.text('Batal'));
      await settleRoute(tester);

      expect(find.text('Keluar?'), findsNothing);
      expect(auth.calls, isEmpty);
      expect(location(tester), '/profile');
    });

    testWidgets('Konfirmasi Keluar memanggil sign out', (tester) async {
      await openProfile(tester);

      await tapKeluar(tester);
      await tester.tap(dialogKeluarButton());
      await settleRoute(tester);

      expect(auth.calls, contains('signOut'));
      expect(location(tester), '/login');
    });

    testWidgets('Antrean pending > 0 ditampilkan di dialog Keluar',
        (tester) async {
      final store = FakeOfflineStore();
      await store.enqueue(
        uid: 'uid-1',
        id: 'q-1',
        type: TransactionType.expense,
        amount: 5000,
        description: 'Kopi',
        date: '2026-12-29',
        now: DateTime(2026, 12, 29),
      );
      await openProfile(tester, store: store, connected: false);

      await tapKeluar(tester);

      expect(
        find.text(
          'Ada 1 catatan belum terkirim. Catatan tetap tersimpan di HP ini dan dikirim saat kamu masuk lagi.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Batal'));
      await settleRoute(tester);
      expect(await store.pendingCount('uid-1'), 1);
    });

    testWidgets('pendingCount gagal dibaca -> dialog tetap tampil teks default',
        (tester) async {
      final store = FakeOfflineStore()..pendingCountShouldFail = true;
      await openProfile(tester, store: store);

      await tapKeluar(tester);

      expect(find.text('Keluar?'), findsOneWidget);
      expect(find.text('Kamu yakin ingin keluar dari akun ini?'), findsOneWidget);
      expect(auth.calls, isEmpty);
    });

    testWidgets('Ketukan berulang tidak membuka dialog dobel', (tester) async {
      final store = FakeOfflineStore()..pendingCountGate = Completer<void>();
      await openProfile(tester, store: store);

      await scrollUntilFound(
        tester,
        find.widgetWithText(AppButton, 'Keluar'),
      );
      await tester.tap(find.widgetWithText(AppButton, 'Keluar'));
      await settle(tester);
      await tester.tap(find.widgetWithText(AppButton, 'Keluar'));
      await settle(tester);

      store.pendingCountGate!.complete();
      await settle(tester);

      expect(find.text('Keluar?'), findsOneWidget);
      await tester.tap(find.text('Batal'));
      await settleRoute(tester);
      expect(auth.calls, isEmpty);
    });
  });

  group('Ubah kata sandi di aplikasi', () {
    Future<void> openChangePassword(WidgetTester tester) async {
      await auth.signInAs('uid-1', name: 'Andi');
      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await settle(tester);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
      await settleRoute(tester);
      await scrollUntilFound(
        tester,
        find.widgetWithText(AppButton, 'Ubah kata sandi'),
      );
      await tester.tap(find.widgetWithText(AppButton, 'Ubah kata sandi'));
      await settleRoute(tester);
      expect(location(tester), '/profile/password');
    }

    Future<void> fillAndSubmit(
      WidgetTester tester, {
      String oldPassword = 'sandiLama1',
      String newPassword = ' rahasiaBaru1 ',
      String confirmPassword = ' rahasiaBaru1 ',
    }) async {
      await tester.enterText(field('Kata sandi lama'), oldPassword);
      await tester.enterText(field('Kata sandi baru'), newPassword);
      await tester.enterText(field('Ulangi kata sandi baru'), confirmPassword);
      await settle(tester);
      await scrollUntilFound(
        tester,
        find.widgetWithText(AppButton, 'Simpan'),
      );
      await tester.tap(find.widgetWithText(AppButton, 'Simpan'));
      await settleRoute(tester);
    }

    testWidgets('Sukses: reauthenticate, updatePassword, token, snackbar, tanpa email',
        (tester) async {
      await openChangePassword(tester);

      expect(find.text('Ubah kata sandi'), findsWidgets);
      expect(find.byTooltip('Kembali'), findsOneWidget);
      expect(find.text('Kata sandi lama'), findsOneWidget);
      expect(find.text('Kata sandi baru'), findsOneWidget);
      expect(find.text('Ulangi kata sandi baru'), findsOneWidget);
      expect(find.byTooltip('Tampilkan sandi'), findsNWidgets(3));

      await fillAndSubmit(tester);

      expect(auth.calls, contains('reauthenticate'));
      expect(auth.calls, isNot(contains('sendPasswordResetEmail')));
      final user = auth.currentFakeUser!;
      expect(user.calls, contains('updatePassword'));
      expect(user.calls, contains('getIdToken(force)'));
      expect(user.passwordUpdated, isTrue);
      expect(location(tester), '/profile');
      expect(find.byType(SnackBar), findsWidgets);
      expect(find.text('Kata sandi diubah'), findsOneWidget);
      expect(auth.currentFakeUser, isNotNull);
    });

    testWidgets('Kegagalan getIdToken(true) diabaikan saat updatePassword sukses',
        (tester) async {
      await openChangePassword(tester);
      final user = auth.currentFakeUser!
        ..getIdTokenErrorCode = 'network-request-failed';

      await fillAndSubmit(tester);

      expect(user.calls, contains('updatePassword'));
      expect(user.calls, contains('getIdToken(force)'));
      expect(location(tester), '/profile');
      expect(find.text('Kata sandi diubah'), findsOneWidget);
      expect(find.byType(ErrorBanner), findsNothing);
    });

    Future<void> expectWrongOldPassword(
      WidgetTester tester,
      String code,
    ) async {
      await openChangePassword(tester);
      auth.reauthenticateErrorCode = code;

      await fillAndSubmit(tester);

      expect(find.text('Kata sandi lama salah'), findsOneWidget);
      expect(location(tester), '/profile/password');
      expect(auth.calls, isNot(contains('sendPasswordResetEmail')));
    }

    testWidgets('Kata sandi lama salah (wrong-password)', (tester) async {
      await expectWrongOldPassword(tester, 'wrong-password');
    });

    testWidgets('Kata sandi lama salah (invalid-credential)', (tester) async {
      await expectWrongOldPassword(tester, 'invalid-credential');
    });

    testWidgets('Validasi ulangan beda, baru sama lama, dan aturan Daftar',
        (tester) async {
      await openChangePassword(tester);
      await fillAndSubmit(
        tester,
        oldPassword: 'sandiLama1',
        newPassword: 'rahasiaBaru1',
        confirmPassword: 'rahasiaLain1',
      );
      expect(find.text('Ulangi kata sandi baru tidak sama'), findsOneWidget);
      expect(auth.calls, isEmpty);

      await fillAndSubmit(
        tester,
        oldPassword: 'sandiLama1',
        newPassword: 'sandiLama1',
        confirmPassword: 'sandiLama1',
      );
      expect(
        find.text('Kata sandi baru tidak boleh sama dengan kata sandi lama'),
        findsOneWidget,
      );
      expect(auth.calls, isEmpty);

      await fillAndSubmit(
        tester,
        oldPassword: 'sandiLama1',
        newPassword: '123',
        confirmPassword: '123',
      );
      expect(find.text('Kata sandi baru minimal 6 karakter'), findsOneWidget);
      expect(auth.calls, isEmpty);
      expect(location(tester), '/profile/password');
    });

    testWidgets('Offline saat updatePassword menampilkan pesan Indonesia',
        (tester) async {
      await openChangePassword(tester);
      auth.currentFakeUser!.updatePasswordErrorCode = 'network-request-failed';

      await fillAndSubmit(tester);

      expect(
        find.text('Koneksi internet gagal. Periksa jaringan Anda'),
        findsOneWidget,
      );
      expect(location(tester), '/profile/password');
    });

    testWidgets('Saat menyimpan, tombol kembali top bar & HP dinonaktifkan',
        (tester) async {
      await openChangePassword(tester);
      auth.reauthenticateGate = Completer<void>();

      await fillAndSubmit(tester);

      expect(location(tester), '/profile/password');
      final backButton = tester.widget<IconButton>(
        find.ancestor(
          of: find.byTooltip('Kembali'),
          matching: find.byType(IconButton),
        ),
      );
      expect(backButton.onPressed, isNull);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(location(tester), '/profile/password');

      auth.reauthenticateGate!.complete();
      await settleRoute(tester);
      expect(location(tester), '/profile');
    });
  });
}
