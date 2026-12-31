import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_target.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/shared/widgets/hard_shadow.dart';

import 'fakes.dart';
import 'widget_test.dart';

String location(WidgetTester tester) =>
    (tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig
            as GoRouter)
        .state
        .matchedLocation;

void main() {
  late FakeAuthGateway auth;
  late FakeProfileApi api;
  late FakeTransactionsApi txApi;
  late FakeSavingsApi savingsApi;
  late FakeOfflineStore store;
  late FakeConnectivityGateway connectivity;

  setUp(() {
    auth = FakeAuthGateway();
    api = FakeProfileApi(auth);
    txApi = FakeTransactionsApi(auth);
    savingsApi = FakeSavingsApi(auth);
    store = FakeOfflineStore();
    connectivity = FakeConnectivityGateway();

    txApi.seed('uid-1', [
      TransactionItem(
        id: 'tx-1',
        type: TransactionType.income,
        amount: 150000,
        description: 'Gaji Bulanan',
        date: '2026-12-28',
        createdAt: DateTime(2026, 12, 28, 10),
      ),
    ]);
    savingsApi.seedTarget(
      'uid-1',
      SavingsTarget(
        id: 't-1',
        name: 'Liburan',
        targetAmount: 1000000,
        savedAmount: 250000,
        createdAt: DateTime(2026, 12, 27),
      ),
    );
  });

  tearDown(() async {
    connectivity.dispose();
    auth.dispose();
    await Future<void>.delayed(Duration.zero);
  });

  Future<void> pumpApp(WidgetTester tester, {bool reduceMotion = false}) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: buildTestApp(auth, api, txApi, store, connectivity, savingsApi),
      ),
    );
    await settle(tester);
  }

  testWidgets('Beranda: hanya Profil dan Lihat semua yang bisa diklik', (
    tester,
  ) async {
    await pumpApp(tester);

    // Kartu Tabungan dan Statistik hanya informasi (tanpa InkWell / HardShadow).
    expect(
      find.ancestor(
        of: find.text('Tabungan'),
        matching: find.byType(HardShadow),
      ),
      findsNothing,
    );
    expect(
      find.ancestor(of: find.text('Per pekan'), matching: find.byType(InkWell)),
      findsNothing,
    );

    await tester.tap(find.text('Tabungan'));
    await settle(tester);
    expect(location(tester), '/');

    await tester.tap(find.text('Per pekan'));
    await settle(tester);
    expect(location(tester), '/');

    await tester.tap(find.text('Lihat semua'));
    await settle(tester);
    expect(location(tester), '/riwayat');

    await tester.tap(find.text('Beranda'));
    await settle(tester);
    await tester.tap(find.text('Profil'));
    await settle(tester);
    expect(location(tester), '/profile');
  });

  testWidgets(
    'Riwayat: kartu transaksi memakai HardShadow, sekali ketuk terbuka, '
    'geser membatalkan, reduce motion tetap bekerja',
    (tester) async {
      await pumpApp(tester);
      await tester.tap(find.text('Riwayat'));
      await settle(tester);

      final card = find.text('Gaji Bulanan').first;
      expect(
        find.ancestor(of: card, matching: find.byType(HardShadow)),
        findsOneWidget,
      );

      final gesture = await tester.startGesture(tester.getCenter(card));
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.up();
      await settle(tester);
      expect(find.text('Ubah'), findsNothing);

      await tester.tap(card);
      await settle(tester);
      expect(find.text('Ubah'), findsOneWidget);
      expect(find.text('Hapus'), findsOneWidget);
    },
  );

  testWidgets(
    'Menabung: kartu target memakai HardShadow, sekali ketuk terbuka, '
    'geser membatalkan, reduce motion tetap bekerja',
    (tester) async {
      await pumpApp(tester);
      await tester.tap(find.text('Nabung'));
      await settle(tester);

      final card = find.text('Liburan').first;
      expect(
        find.ancestor(of: card, matching: find.byType(HardShadow)),
        findsOneWidget,
      );

      final gesture = await tester.startGesture(tester.getCenter(card));
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.up();
      await settle(tester);
      expect(location(tester), '/nabung');

      await tester.tap(card);
      await settle(tester);
      expect(location(tester), '/savings/targets/detail');
    },
  );

  testWidgets(
    'Reduce motion: kartu Riwayat & Menabung tetap terbuka sekali ketuk',
    (tester) async {
      await pumpApp(tester, reduceMotion: true);
      await tester.tap(find.text('Riwayat'));
      await settle(tester);

      await tester.tap(find.text('Gaji Bulanan').first);
      await settle(tester);
      expect(find.text('Ubah'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await settle(tester);
      await tester.tap(find.text('Nabung'));
      await settle(tester);

      await tester.tap(find.text('Liburan').first);
      await settle(tester);
      expect(location(tester), '/savings/targets/detail');
    },
  );

  testWidgets('Kartu informasi di Menabung tidak memakai efek tekan', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.text('Nabung'));
    await settle(tester);

    expect(
      find.ancestor(
        of: find.text('Total tabungan'),
        matching: find.byType(HardShadow),
      ),
      findsNothing,
    );
  });
}
