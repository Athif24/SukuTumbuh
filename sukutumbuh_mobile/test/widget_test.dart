import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:sukutumbuh_mobile/core/offline/offline_providers.dart';
import 'package:sukutumbuh_mobile/features/auth/providers/auth_providers.dart';
import 'package:sukutumbuh_mobile/features/reminders/providers/reminder_providers.dart';
import 'package:sukutumbuh_mobile/features/update/providers/update_providers.dart';
import 'package:sukutumbuh_mobile/main.dart';

import 'fakes.dart';

Widget buildTestApp(
  FakeAuthGateway auth,
  FakeProfileApi api, [
  FakeTransactionsApi? transactionsApi,
  FakeOfflineStore? offlineStore,
  FakeConnectivityGateway? connectivity,
  FakeSavingsApi? savingsApi,
  FakeReminderNotificationGateway? reminderGateway,
  FakePasswordResetApi? passwordResetApi,
  FakeGithubReleaseApi? releaseApi,
  FakeAppVersionInfoReader? versionReader,
  FakeUpdateInstaller? installer,
]) {
  return ProviderScope(
    overrides: [
      authGatewayProvider.overrideWithValue(auth),
      reminderNotificationGatewayProvider.overrideWithValue(
        reminderGateway ?? FakeReminderNotificationGateway(),
      ),
      profileApiProvider.overrideWithValue(api),
      transactionsApiProvider.overrideWithValue(
        transactionsApi ?? FakeTransactionsApi(auth),
      ),
      savingsApiProvider.overrideWithValue(savingsApi ?? FakeSavingsApi(auth)),
      passwordResetApiProvider.overrideWithValue(
        passwordResetApi ?? FakePasswordResetApi(),
      ),
      offlineStoreProvider.overrideWithValue(offlineStore ?? FakeOfflineStore()),
      connectivityGatewayProvider.overrideWithValue(
        connectivity ?? FakeConnectivityGateway(),
      ),
      githubReleaseApiProvider.overrideWithValue(
        releaseApi ?? FakeGithubReleaseApi(),
      ),
      appVersionInfoReaderProvider.overrideWithValue(
        versionReader ?? FakeAppVersionInfoReader(),
      ),
      updateInstallerProvider.overrideWithValue(
        installer ?? FakeUpdateInstaller(),
      ),
      updateTempDirectoryProvider.overrideWithValue(
        () async => Directory.systemTemp,
      ),
    ],
    child: const SukuTumbuhApp(),
  );
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 52; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// Menyelesaikan animasi transisi rute GoRouter (~300ms) sebelum interaksi berikutnya.
Future<void> settleRoute(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 400));
  await settle(tester);
}

Iterable<ScrollableState> _scrollables(WidgetTester tester) => find
    .byType(Scrollable, skipOffstage: false)
    .evaluate()
    .whereType<StatefulElement>()
    .map((element) => element.state)
    .whereType<ScrollableState>();

Future<void> scrollToTop(WidgetTester tester) async {
  for (final state in _scrollables(tester)) {
    if (state.position.hasContentDimensions) {
      state.position.jumpTo(state.position.minScrollExtent);
    }
  }
  await tester.pump();
}

/// Tata letak baru menambah top bar dan kartu rata-rata, sehingga sebagian
/// konten scrollable berada di bawah viewport saat dites.
bool _hasMatches(Finder finder) {
  try {
    return finder.evaluate().isNotEmpty;
  } catch (_) {
    return false;
  }
}

Future<void> scrollUntilFound(
  WidgetTester tester,
  Finder finder, {
  double step = 250,
}) async {
  if (_hasMatches(finder)) return;
  await scrollToTop(tester);
  for (var i = 0; i < 60 && !_hasMatches(finder); i++) {
    var moved = false;
    for (final state in _scrollables(tester)) {
      final position = state.position;
      if (!position.hasContentDimensions ||
          position.pixels >= position.maxScrollExtent - 1) {
        continue;
      }
      position.jumpTo(
        (position.pixels + step).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
      moved = true;
    }
    await tester.pump(const Duration(milliseconds: 16));
    if (!moved) break;
  }
  await settle(tester);
}

void main() {
  late FakeAuthGateway auth;
  late FakeProfileApi api;

  setUp(() {
    auth = FakeAuthGateway();
    api = FakeProfileApi(auth);
  });

  tearDown(() => auth.dispose());

  testWidgets('Belum login diarahkan ke layar Masuk', (tester) async {
    await tester.pumpWidget(buildTestApp(auth, api));
    await settle(tester);

    expect(find.text('Masuk'), findsWidgets);
    expect(find.text('Lupa sandi?'), findsOneWidget);
    expect(find.text('Belum punya akun? Daftar'), findsOneWidget);
  });

  testWidgets('Beranda menampilkan saldo dari GET /transactions/summary',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    final txApi = FakeTransactionsApi(auth);
    await tester.pumpWidget(buildTestApp(auth, api, txApi));
    await settle(tester);

    expect(find.text('Saldo tersedia'), findsOneWidget);
    expect(find.text('Pemasukan'), findsOneWidget);
    expect(find.text('Pengeluaran'), findsOneWidget);
    expect(find.text('Catatan terbaru'), findsOneWidget);
    expect(txApi.calls, contains('GET /transactions/summary'));
    expect(api.calls, contains('GET /me'));
  });

  testWidgets('Layar kosong Beranda saat belum ada catatan', (tester) async {
    await auth.signInAs('uid-1', name: null);
    await tester.pumpWidget(buildTestApp(auth, api));
    await settle(tester);

    await scrollUntilFound(tester, find.text('Belum ada catatan'));
    expect(find.text('Belum ada catatan'), findsOneWidget);
  });

  testWidgets('Router mengarahkan ke /login saat belum login',
      (tester) async {
    await tester.pumpWidget(buildTestApp(auth, api));
    await settle(tester);

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect((app.routerConfig as GoRouter).state.matchedLocation, '/login');
  });
}
