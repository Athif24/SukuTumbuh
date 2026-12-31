import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_entry.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_target.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/shared/motion/app_motion.dart';
import 'package:sukutumbuh_mobile/shared/widgets/animated_value.dart';

import 'fakes.dart';
import 'widget_test.dart';

Widget rupiahHarness({
  required String visitKey,
  required int? value,
  bool reduceMotion = false,
}) {
  return Directionality(
    textDirection: TextDirection.ltr,
    child: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: ScreenVisitScope(
        visitKey: visitKey,
        child: AnimatedRupiah(
          value: value,
          style: const TextStyle(fontSize: 16),
        ),
      ),
    ),
  );
}

Widget savingsHarness({
  required String visitKey,
  required int saved,
  required int target,
  bool reduceMotion = false,
}) {
  return Directionality(
    textDirection: TextDirection.ltr,
    child: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: ScreenVisitScope(
        visitKey: visitKey,
        child: AnimatedSavingsProgress(
          savedAmount: saved,
          targetAmount: target,
          builder: (context, currentSaved, currentTarget) => Column(
            children: [
              Text('SAVED:$currentSaved'),
              Text('TARGET:$currentTarget'),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('AnimatedRupiah', () {
    testWidgets('mulai dari Rp0, 800 ms, akhir persis data; kunjungan ulang mengulang dari 0',
        (tester) async {
      await tester.pumpWidget(rupiahHarness(visitKey: 'beranda-1', value: 500000));

      expect(find.text('Rp0'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Rp0'), findsNothing);
      expect(find.text('Rp500.000'), findsNothing);

      await settle(tester);
      expect(find.text('Rp500.000'), findsOneWidget);

      // Kunci kunjungan sama -> tidak mengulang.
      await tester.pumpWidget(rupiahHarness(visitKey: 'beranda-1', value: 500000));
      expect(find.text('Rp500.000'), findsOneWidget);

      // Pindah menu lalu kembali -> mulai lagi dari Rp0.
      await tester.pumpWidget(rupiahHarness(visitKey: 'nabung', value: 500000));
      await tester.pumpWidget(rupiahHarness(visitKey: 'beranda-2', value: 500000));
      expect(find.text('Rp0'), findsOneWidget);
      await settle(tester);
      expect(find.text('Rp500.000'), findsOneWidget);
    });

    testWidgets('nominal berubah saat layar terbuka bergerak dari nilai lama ke nilai baru',
        (tester) async {
      await tester.pumpWidget(rupiahHarness(visitKey: 'beranda', value: 500000));
      await settle(tester);
      expect(find.text('Rp500.000'), findsOneWidget);

      await tester.pumpWidget(rupiahHarness(visitKey: 'beranda', value: 800000));
      expect(find.text('Rp0'), findsNothing);
      expect(find.text('Rp800.000'), findsNothing);
      await settle(tester);
      expect(find.text('Rp800.000'), findsOneWidget);
    });

    testWidgets('reduce motion langsung menampilkan nilai akhir', (tester) async {
      await tester.pumpWidget(
        rupiahHarness(visitKey: 'beranda', value: 500000, reduceMotion: true),
      );
      expect(find.text('Rp500.000'), findsOneWidget);
      expect(find.text('Rp0'), findsNothing);
    });
  });

  group('AnimatedSavingsProgress', () {
    testWidgets('target diam, terkumpul naik 0 -> data tiap kali layar dibuka',
        (tester) async {
      await tester.pumpWidget(
        savingsHarness(visitKey: 'detail-1', saved: 400000, target: 1000000),
      );

      expect(find.text('SAVED:0'), findsOneWidget);
      expect(find.text('TARGET:1000000'), findsOneWidget);

      await settle(tester);
      expect(find.text('SAVED:400000'), findsOneWidget);
      expect(find.text('TARGET:1000000'), findsOneWidget);

      await tester.pumpWidget(
        savingsHarness(visitKey: 'detail-2', saved: 400000, target: 1000000),
      );
      expect(find.text('SAVED:0'), findsOneWidget);
      expect(find.text('TARGET:1000000'), findsOneWidget);
      await settle(tester);
      expect(find.text('SAVED:400000'), findsOneWidget);
    });
  });

  group('Integrasi navigasi', () {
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
          id: 'tx-income',
          type: TransactionType.income,
          amount: 500000,
          description: 'Gaji',
          date: '2026-12-28',
          createdAt: DateTime(2026, 12, 28, 10),
        ),
        TransactionItem(
          id: 'tx-expense',
          type: TransactionType.expense,
          amount: 200000,
          description: 'Belanja',
          date: '2026-12-28',
          createdAt: DateTime(2026, 12, 28, 11),
        ),
      ]);
      txApi.totalSavings = 100000;
      savingsApi.seedTarget(
        'uid-1',
        SavingsTarget(
          id: 't-replay',
          name: 'Liburan',
          targetAmount: 1000000,
          savedAmount: 400000,
          createdAt: DateTime(2026, 12, 27),
        ),
      );
      for (var i = 0; i < 4; i++) {
        savingsApi.seedEntry(
          'uid-1',
          SavingsEntry(
            id: 'e-replay-$i',
            targetId: 't-replay',
            type: SavingsEntryType.deposit,
            amount: 100000,
            note: 'Setoran $i',
            date: '2026-12-27',
            createdAt: DateTime(2026, 12, 27, 10, i),
          ),
        );
      }
    });

    tearDown(() async {
      connectivity.dispose();
      auth.dispose();
      await Future<void>.delayed(Duration.zero);
    });

    Future<void> pumpApp(WidgetTester tester) async {
      await auth.signInAs('uid-1', name: 'Andi');
      await tester.pumpWidget(
        buildTestApp(auth, api, txApi, store, connectivity, savingsApi),
      );
      await settle(tester);
    }

    testWidgets('pindah tab Nabung -> Beranda mengulang angka dari Rp0',
        (tester) async {
      await pumpApp(tester);
      expect(find.text('Rp200.000'), findsWidgets);
      expect(find.text('Rp500.000'), findsWidgets);
      expect(find.text('Rp100.000'), findsWidgets);

      await tester.tap(find.text('Nabung'));
      await tester.pump();
      expect(find.text('Rp0'), findsWidgets);
      await settle(tester);
      expect(find.text('Rp100.000'), findsWidgets);
      expect(find.textContaining('Rp400.000 dari'), findsWidgets);
      expect(find.text('40%'), findsWidgets);

      await tester.tap(find.text('Beranda'));
      await tester.pump();
      expect(find.text('Rp0'), findsWidgets);
      expect(find.text('Rp500.000'), findsNothing);

      await settle(tester);
      expect(find.text('Rp200.000'), findsWidgets);
      expect(find.text('Rp500.000'), findsWidgets);
      expect(find.text('Rp100.000'), findsWidgets);
    });

    testWidgets('kembali dari halaman detail target mengulang progres dari 0',
        (tester) async {
      await pumpApp(tester);

      await tester.tap(find.text('Nabung'));
      await settle(tester);
      expect(find.textContaining('Rp400.000 dari'), findsWidgets);
      expect(find.text('40%'), findsWidgets);

      await tester.tap(find.text('Liburan').first);
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('Rp400.000'), findsNothing);
      await tester.pump(const Duration(milliseconds: 160));
      expect(find.text('Rp400.000'), findsNothing);
      await settle(tester);
      expect(find.text('Rp400.000'), findsWidgets);
      expect(find.textContaining('40%'), findsWidgets);

      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.textContaining('Rp400.000 dari'), findsNothing);
      await tester.pump(const Duration(milliseconds: 160));
      expect(find.textContaining('Rp400.000 dari'), findsNothing);
      await settle(tester);
      expect(find.textContaining('Rp400.000 dari'), findsWidgets);
      expect(find.text('40%'), findsWidgets);
    });
  });
}
