import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:sukutumbuh_mobile/features/auth/screens/login_screen.dart';
import 'package:sukutumbuh_mobile/features/home/screens/home_screen.dart';
import 'package:sukutumbuh_mobile/features/savings/screens/savings_screen.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/screens/transactions_screen.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_button.dart';

import 'fakes.dart';
import 'widget_test.dart';

TransactionItem item(String id, String description, int amount,
        {TransactionType type = TransactionType.expense}) =>
    TransactionItem(
      id: id,
      type: type,
      amount: amount,
      description: description,
      date: '2026-12-26',
      createdAt: DateTime(2026, 12, 26, 10),
    );

String location(WidgetTester tester) =>
    (tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig
            as GoRouter)
        .state
        .matchedLocation;

void main() {
  late FakeAuthGateway auth;
  late FakeProfileApi api;
  late FakeTransactionsApi txApi;
  late FakeOfflineStore store;
  late FakeConnectivityGateway connectivity;

  setUp(() {
    auth = FakeAuthGateway();
    api = FakeProfileApi(auth);
    txApi = FakeTransactionsApi(auth);
    store = FakeOfflineStore();
    connectivity = FakeConnectivityGateway();
  });

  tearDown(() async {
    connectivity.dispose();
    auth.dispose();
    await Future<void>.delayed(Duration.zero);
  });

  void goOffline() {
    connectivity.setConnected(false);
    api.getMeErrorCode = 'network';
    txApi.getSummaryErrorCode = 'network';
    txApi.listErrorCode = 'network';
  }

  /// Koneksi pulih, tetapi server masih gagal (500) → request benar-benar
  /// dilakukan dan gagal, sehingga banner offline belum boleh hilang.
  void goOnlineWithServerFailure() {
    connectivity.setConnected(true);
    api.getMeErrorCode = null;
    txApi.getSummaryErrorCode = '500';
    txApi.listErrorCode = '500';
  }

  void goOnlineHealthy() {
    connectivity.setConnected(true);
    api.getMeErrorCode = null;
    txApi.getSummaryErrorCode = null;
    txApi.listErrorCode = null;
  }

  Future<void> openTab(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await settle(tester);
  }

  Future<void> pullToRefresh(WidgetTester tester, Type screenType) async {
    final gesture = await tester.startGesture(
      tester.getCenter(
        find.descendant(
          of: find.byType(screenType),
          matching: find.byType(RefreshIndicator),
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(const Offset(0, 100));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();
  }

  testWidgets('Cache tersimpan saat sukses dan tampil saat offline',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    txApi.seed('uid-1', [
      item('tx-1', 'Kopi pagi', 15000),
      item('tx-2', 'Bonus', 40000, type: TransactionType.income),
    ]);
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    // Kunjungi Riwayat saat online agar halaman pertama ikut ter-cache.
    await openTab(tester, 'Riwayat');
    await settle(tester);
    await openTab(tester, 'Beranda');
    await settle(tester);

    final snapshot = await store.readSnapshot('uid-1');
    expect(snapshot, isNotNull);
    expect(snapshot!.summary!.balance, 25000);
    expect(snapshot.recent!.map((e) => e.description), containsAll(['Kopi pagi', 'Bonus']));
    expect(snapshot.historyFirstPage!.items, hasLength(2));
    expect(find.text('Rp25.000'), findsOneWidget);

    goOffline();
    await settle(tester);

    expect(find.text('Offline, data terakhir'), findsOneWidget);
    expect(find.byType(ErrorBanner), findsNothing);
    expect(find.text('Rp25.000'), findsOneWidget);
    expect(find.text('Kopi pagi'), findsWidgets);
    expect(find.text('Bonus'), findsWidgets);

    // Halaman pertama Riwayat juga memakai cache saat offline.
    await openTab(tester, 'Riwayat');
    expect(find.text('Offline, data terakhir'), findsOneWidget);
    expect(find.text('Kopi pagi'), findsWidgets);
    expect(find.text('Bonus'), findsWidgets);
    expect(find.byType(ErrorBanner), findsNothing);
  });

  testWidgets('Cache terisolasi per akun', (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    txApi.seed('uid-1', [item('tx-a', 'Kopi A', 10000)]);
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    expect(await store.readSnapshot('uid-1'), isNotNull);
    expect(await store.readSnapshot('uid-2'), isNull);

    txApi.seed('uid-2', [item('tx-b', 'Teh B', 20000)]);
    await auth.signInAs('uid-2', name: 'Budi');
    await settle(tester);
    expect(find.text('Teh B'), findsWidgets);
    expect(find.text('Kopi A'), findsNothing);

    goOffline();
    await settle(tester);
    expect(find.text('Offline, data terakhir'), findsOneWidget);
    expect(find.text('Teh B'), findsWidgets);
    expect(find.text('Kopi A'), findsNothing);
    expect(await store.readSnapshot('uid-1'), isNotNull);
    expect(await store.readSnapshot('uid-2'), isNotNull);
  });

  testWidgets('Keluar tetap menyimpan cache dan dipakai saat masuk lagi offline',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    txApi.seed('uid-1', [item('tx-1', 'Roti', 12000)]);
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);

    await tester.tap(find.byTooltip('Profil'));
    await settle(tester);
    expect(location(tester), '/profile');
    await tester.tap(find.widgetWithText(AppButton, 'Keluar'));
    await settle(tester);
    expect(location(tester), '/login');
    expect(await store.readSnapshot('uid-1'), isNotNull);

    goOffline();
    await auth.signInAs('uid-1', name: 'Andi');
    await settle(tester);

    expect(location(tester), '/');
    expect(find.text('Offline, data terakhir'), findsOneWidget);
    expect(find.text('Roti'), findsWidgets);
    expect(find.text('-Rp12.000'), findsOneWidget);
  });

  testWidgets('Antrean kosong: offline lalu online → banner hilang setelah '
      'snapshot server berhasil', (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    txApi.seed('uid-1', [item('tx-1', 'Roti', 12000)]);
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    expect(await store.readQueue('uid-1'), isEmpty);
    expect(await store.readSavingsQueue('uid-1'), isEmpty);
    expect(await store.readSavingsPendingDelete('uid-1'), isEmpty);

    goOffline();
    await settle(tester);
    expect(find.text('Offline, data terakhir'), findsOneWidget);

    final callsBefore = txApi.calls.length;
    goOnlineHealthy();
    await settle(tester);

    expect(
      txApi.calls.skip(callsBefore),
      contains('GET /transactions/summary'),
    );
    expect(find.text('Offline, data terakhir'), findsNothing);
    expect(await store.readQueue('uid-1'), isEmpty);
  });

  testWidgets('Request gagal walau koneksi pulih → banner tetap; '
      'pull-to-refresh Beranda setelah sukses menghilangkannya',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    txApi.seed('uid-1', [item('tx-1', 'Roti', 12000)]);
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);

    goOffline();
    await settle(tester);
    expect(find.text('Offline, data terakhir'), findsOneWidget);

    final callsBefore = txApi.calls.length;
    goOnlineWithServerFailure();
    await settle(tester);
    expect(
      txApi.calls.skip(callsBefore),
      contains('GET /transactions/summary'),
    );
    expect(find.text('Offline, data terakhir'), findsOneWidget);

    goOnlineHealthy();
    await pullToRefresh(tester, HomeScreen);
    expect(find.text('Offline, data terakhir'), findsNothing);
  });

  testWidgets('Pull-to-refresh Riwayat & Menabung menghilangkan banner '
      'setelah request ke server berhasil', (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    txApi.seed('uid-1', [item('tx-1', 'Roti', 12000)]);
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await openTab(tester, 'Riwayat');

    goOffline();
    await settle(tester);
    expect(find.text('Offline, data terakhir'), findsOneWidget);

    goOnlineWithServerFailure();
    await settle(tester);
    expect(find.text('Offline, data terakhir'), findsOneWidget);

    goOnlineHealthy();
    await pullToRefresh(tester, TransactionsScreen);
    expect(find.text('Offline, data terakhir'), findsNothing);

    goOffline();
    await settle(tester);
    expect(find.text('Offline, data terakhir'), findsOneWidget);

    goOnlineWithServerFailure();
    await settle(tester);
    expect(find.text('Offline, data terakhir'), findsOneWidget);

    await openTab(tester, 'Nabung');
    goOnlineHealthy();
    await pullToRefresh(tester, SavingsScreen);
    expect(find.text('Offline, data terakhir'), findsNothing);
  });
}
