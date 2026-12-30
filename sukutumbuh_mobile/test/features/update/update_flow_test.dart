import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:sukutumbuh_mobile/features/home/screens/home_screen.dart';
import 'package:sukutumbuh_mobile/features/update/data/github_release_api.dart';
import 'package:sukutumbuh_mobile/features/update/models/app_release.dart';
import 'package:sukutumbuh_mobile/features/update/providers/update_providers.dart';
import 'package:sukutumbuh_mobile/features/update/widgets/update_dialog.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_button.dart';

import '../../fakes.dart';
import '../../widget_test.dart';

void main() {
  group('Update dialog', () {
    testWidgets(
      'dialog biasa menampilkan Nanti Saja dan bisa ditutup lewat tombol',
      (tester) async {
        final release = _release();
        await _pumpDialogHost(tester, release: release, force: false);

        expect(find.text('Pembaruan tersedia'), findsOneWidget);
        expect(find.text('1.0.0 \u2192 1.0.1'), findsOneWidget);
        expect(find.text('Yang baru'), findsOneWidget);
        expect(find.text('Perbaikan bug.'), findsOneWidget);
        expect(find.text('Nanti Saja'), findsOneWidget);

        // Barrier tap tidak menutup (barrierDismissible false untuk dialog biasa).
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.text('Pembaruan tersedia'), findsOneWidget);

        await tester.tap(find.text('Nanti Saja'));
        await tester.pumpAndSettle();
        expect(find.text('Pembaruan tersedia'), findsNothing);
      },
    );

    testWidgets(
      'dialog [FORCE] menyembunyikan Nanti Saja dan tidak bisa ditutup Back',
      (tester) async {
        final release = _release(force: true);
        await _pumpDialogHost(tester, release: release, force: true);

        expect(find.text('Nanti Saja'), findsNothing);

        // Barrier tap tidak menutup (barrierDismissible false).
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.text('Pembaruan tersedia'), findsOneWidget);

        // Back tidak menutup.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('Pembaruan tersedia'), findsOneWidget);
      },
    );

    testWidgets('body "[FORCE]\\r\\nUji pembaruan" menampilkan teks tanpa tag', (
      tester,
    ) async {
      final release = _release(force: true, body: '[FORCE]\r\nUji pembaruan');
      await _pumpDialogHost(tester, release: release, force: release.isForce);

      expect(find.text('Uji pembaruan'), findsOneWidget);
      expect(_findTextWithForceTag(), findsNothing);
      expect(find.text('Nanti Saja'), findsNothing);
    });

    testWidgets('tag huruf kecil di tengah teks ikut dihapus', (tester) async {
      final release = _release(
        body: 'Perbaikan [force] bug dan [FoRcE] lainnya',
      );
      await _pumpDialogHost(tester, release: release, force: release.isForce);

      expect(find.text('Perbaikan  bug dan  lainnya'), findsOneWidget);
      expect(_findTextWithForceTag(), findsNothing);
      expect(find.text('Nanti Saja'), findsOneWidget);
    });

    testWidgets('body hanya berisi [FORCE] menampilkan teks fallback', (
      tester,
    ) async {
      final release = _release(force: true, body: '[FORCE]');
      await _pumpDialogHost(tester, release: release, force: release.isForce);

      expect(find.text('Perbaikan dan peningkatan.'), findsOneWidget);
      expect(_findTextWithForceTag(), findsNothing);
      expect(find.text('Nanti Saja'), findsNothing);
    });

    testWidgets(
      'menampilkan progress dan membatalkan unduhan saat Nanti Saja',
      (tester) async {
        await tester.runAsync(() async {
          final tempDir = await Directory.systemTemp.createTemp(
            'sukutumbuh-upd-progress',
          );
          try {
            final api = FakeGithubReleaseApi()
              ..downloadDelay = const Duration(seconds: 5);
            final container = await _pumpDialogHost(
              tester,
              release: _release(),
              force: false,
              api: api,
              tempDir: tempDir,
              useRealAsync: true,
            );

            await tester.tap(find.text('Update Sekarang'));
            await _pumpReal(tester);
            await _waitForStatus(container, UpdateStatus.downloading);
            await tester.pump();
            // Biarkan onReceiveProgress (10/100) terkirim.
            await Future<void>.delayed(const Duration(milliseconds: 50));
            await tester.pump();

            expect(api.downloadCalls, 1);
            expect(find.text('Mengunduh...'), findsOneWidget);
            expect(find.text('10%'), findsOneWidget);
            expect(find.byType(LinearProgressIndicator), findsOneWidget);

            // Nanti Saja saat mengunduh: batalkan unduhan lalu tutup dialog.
            await tester.tap(find.text('Nanti Saja'));
            await _pumpReal(tester, times: 6);
            await tester.pump();

            expect(api.lastCancelToken?.isCancelled, isTrue);
            final state = container.read(updateControllerProvider);
            expect(state.status, UpdateStatus.available);
            expect(state.message, isNull);
            expect(find.text('Pembaruan tersedia'), findsNothing);
          } finally {
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          }
        });
      },
    );

    testWidgets('pembatalan unduhan saat dialog dispose bukan error', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final tempDir = await Directory.systemTemp.createTemp(
          'sukutumbuh-upd-cancel',
        );
        try {
          final api = FakeGithubReleaseApi()
            ..downloadDelay = const Duration(seconds: 5);
          final container = await _pumpDialogHost(
            tester,
            release: _release(),
            force: false,
            api: api,
            tempDir: tempDir,
            useRealAsync: true,
          );

          await tester.tap(find.text('Update Sekarang'));
          await _pumpReal(tester);
          await _waitForStatus(container, UpdateStatus.downloading);

          // Tutup dialog langsung lewat route pop (memicu dispose dialog).
          final dialogContext = tester.element(find.byType(Dialog));
          Navigator.of(dialogContext).pop();
          await _pumpReal(tester, times: 8);
          await tester.pump();

          expect(api.lastCancelToken?.isCancelled, isTrue);
          final state = container.read(updateControllerProvider);
          expect(state.status, isNot(UpdateStatus.downloadFailed));
          expect(state.status, UpdateStatus.available);
          expect(state.message, isNull);
          expect(find.text('Pembaruan tersedia'), findsNothing);
        } finally {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        }
      });
    });

    testWidgets(
      'installApk error menampilkan pesan jelas dan aksi Pasang/Browser',
      (tester) async {
        final installer = FakeUpdateInstaller()
          ..installError = 'Gagal membuka pemasang.';
        final container = await _pumpDialogHost(
          tester,
          release: _release(),
          force: false,
          installer: installer,
        );

        container.read(updateControllerProvider.notifier).state = container
            .read(updateControllerProvider)
            .copyWith(
              status: UpdateStatus.readyToInstall,
              release: _release(),
              installedVersion: '1.0.0',
              downloadedPath: '/tmp/sukutumbuh/app.apk',
              progress: 1,
            );
        await tester.pump();

        await tester.tap(find.text('Pasang'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('Gagal membuka pemasang.'), findsOneWidget);
        expect(find.text('Pasang'), findsOneWidget);
        expect(find.text('Unduh lewat browser'), findsOneWidget);
        expect(installer.calls, contains('installApk'));
      },
    );
  });

  group('Beranda - auto-check update', () {
    testWidgets(
      'HomeScreen dibuat ulang setelah dialog ditutup tidak menampilkan dialog lagi',
      (tester) async {
        final auth = FakeAuthGateway();
        final api = FakeProfileApi(auth);
        final txApi = FakeTransactionsApi(auth);
        final releaseApi = FakeGithubReleaseApi()
          ..result = ReleaseCheckResult.update(_release());
        addTearDown(() async {
          auth.dispose();
          await Future<void>.delayed(Duration.zero);
        });
        await auth.signInAs('uid-1', name: 'Andi');

        String location() =>
            (tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig
                    as GoRouter)
                .state
                .matchedLocation;
        int fetchCount() => releaseApi.calls
            .where((call) => call.startsWith('fetchLatestRelease:'))
            .length;

        await tester.pumpWidget(
          buildTestApp(
            auth,
            api,
            txApi,
            null,
            null,
            null,
            null,
            null,
            releaseApi,
            FakeAppVersionInfoReader(version: '1.0.0'),
            FakeUpdateInstaller(),
          ),
        );
        await settle(tester);
        await tester.pumpAndSettle();

        // Cold start: auto-check menemukan update dan menampilkan dialog.
        expect(find.text('Pembaruan tersedia'), findsOneWidget);
        expect(fetchCount(), 1);

        await tester.tap(find.text('Nanti Saja'));
        await tester.pumpAndSettle();
        expect(find.text('Pembaruan tersedia'), findsNothing);

        // Logout lewat UI Profil agar HomeScreen di-dispose oleh router.
        await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
        await settle(tester);
        await scrollUntilFound(
          tester,
          find.widgetWithText(AppButton, 'Keluar'),
        );
        await tester.tap(find.widgetWithText(AppButton, 'Keluar'));
        await settle(tester);
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.widgetWithText(FilledButton, 'Keluar'),
          ),
        );
        await settleRoute(tester);
        expect(location(), '/login');
        expect(find.byType(HomeScreen), findsNothing);

        // Login lagi dalam proses aplikasi sama: HomeScreen dibuat ulang.
        await auth.signInAs('uid-1', name: 'Andi');
        await settleRoute(tester);
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();

        expect(location(), '/');
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(find.text('Pembaruan tersedia'), findsNothing);
        expect(fetchCount(), 1);
      },
    );
  });

  group('Profil - bagian Aplikasi', () {
    testWidgets('menampilkan versi dan tombol Cek Pembaruan', (tester) async {
      final auth = FakeAuthGateway();
      final api = FakeProfileApi(auth);
      final txApi = FakeTransactionsApi(auth);
      addTearDown(() async {
        auth.dispose();
        await Future<void>.delayed(Duration.zero);
      });
      await auth.signInAs('uid-1', name: 'Andi');

      await tester.pumpWidget(
        buildTestApp(
          auth,
          api,
          txApi,
          null,
          null,
          null,
          null,
          null,
          FakeGithubReleaseApi(), // no update
          FakeAppVersionInfoReader(version: '1.2.3'),
          FakeUpdateInstaller(),
        ),
      );
      await settle(tester);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
      await settle(tester);

      await scrollUntilFound(tester, find.text('Aplikasi'));
      expect(find.text('Aplikasi'), findsOneWidget);
      expect(find.text('Versi 1.2.3'), findsOneWidget);
      expect(find.text('Cek Pembaruan'), findsOneWidget);
    });

    testWidgets('manual cek menampilkan pesan sudah terbaru', (tester) async {
      final auth = FakeAuthGateway();
      final api = FakeProfileApi(auth);
      final txApi = FakeTransactionsApi(auth);
      final releaseApi = FakeGithubReleaseApi()
        ..result = const ReleaseCheckResult.upToDate();
      addTearDown(() async {
        auth.dispose();
        await Future<void>.delayed(Duration.zero);
      });
      await auth.signInAs('uid-1', name: 'Andi');

      await tester.pumpWidget(
        buildTestApp(
          auth,
          api,
          txApi,
          null,
          null,
          null,
          null,
          null,
          releaseApi,
          FakeAppVersionInfoReader(version: '1.0.0'),
          FakeUpdateInstaller(),
        ),
      );
      await settle(tester);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
      await settle(tester);
      final cekButton = find.widgetWithText(FilledButton, 'Cek Pembaruan');
      await tester.ensureVisible(cekButton);
      await tester.pumpAndSettle();
      await tester.tap(cekButton);
      await tester.pumpAndSettle();

      expect(find.text('Aplikasi sudah versi terbaru'), findsOneWidget);
    });
  });
}

Finder _findTextWithForceTag() {
  final pattern = RegExp(r'\[force\]', caseSensitive: false);
  return find.byWidgetPredicate(
    (widget) => widget is Text && pattern.hasMatch(widget.data ?? ''),
  );
}

AppRelease _release({bool force = false, String? body}) {
  return AppRelease(
    tagName: 'v1.0.1',
    version: '1.0.1',
    body: body ?? (force ? '[FORCE] Harus update' : 'Perbaikan bug.'),
    apkUrl: 'https://example.com/app.apk',
    apkSize: 100,
    isForce: force,
  );
}

Future<void> _pumpReal(WidgetTester tester, {int times = 4}) async {
  for (var i = 0; i < times; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _waitForStatus(
  ProviderContainer container,
  UpdateStatus expected,
) async {
  for (var i = 0; i < 50; i++) {
    if (container.read(updateControllerProvider).status == expected) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

Future<ProviderContainer> _pumpDialogHost(
  WidgetTester tester, {
  required AppRelease release,
  required bool force,
  FakeGithubReleaseApi? api,
  FakeUpdateInstaller? installer,
  Directory? tempDir,
  bool useRealAsync = false,
}) async {
  final releaseApi = api ?? FakeGithubReleaseApi();
  final resolvedTempDir = tempDir ?? Directory.systemTemp;
  final container = ProviderContainer(
    overrides: [
      githubReleaseApiProvider.overrideWithValue(releaseApi),
      appVersionInfoReaderProvider.overrideWithValue(
        FakeAppVersionInfoReader(),
      ),
      updateInstallerProvider.overrideWithValue(
        installer ?? FakeUpdateInstaller(),
      ),
      updateTempDirectoryProvider.overrideWithValue(
        () async => resolvedTempDir,
      ),
    ],
  );
  addTearDown(container.dispose);

  container.read(updateControllerProvider.notifier).state = container
      .read(updateControllerProvider)
      .copyWith(
        status: UpdateStatus.available,
        release: release,
        installedVersion: '1.0.0',
      );

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showUpdateDialog(context, force: force),
                child: const Text('Buka'),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  await tester.tap(find.text('Buka'));
  if (useRealAsync) {
    await _pumpReal(tester, times: 6);
  } else {
    await tester.pumpAndSettle();
  }
  return container;
}
