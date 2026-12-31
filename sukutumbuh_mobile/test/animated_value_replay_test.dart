import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_entry.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_target.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/shared/motion/app_motion.dart';
import 'package:sukutumbuh_mobile/shared/widgets/animated_value.dart';
import 'package:sukutumbuh_mobile/shared/widgets/skeleton_shimmer.dart';

import 'fakes.dart';
import 'widget_test.dart';

Widget rupiahHarness({
  required ValueMotionSession session,
  required String motionKey,
  required int? value,
  int branch = 0,
  bool visible = true,
  bool reduceMotion = false,
}) {
  return MediaQuery(
    data: MediaQueryData(disableAnimations: reduceMotion),
    child: MaterialApp(
      home: ValueMotionSessionScope(
        session: session,
        child: ScreenVisitScope(
          activeBranch: visible ? branch : -1,
          shellVisible: true,
          child: AnimatedRupiah(
            motionKey: motionKey,
            branch: branch,
            value: value,
            style: const TextStyle(fontSize: 16),
          ),
        ),
      ),
    ),
  );
}

Widget savingsHarness({
  required ValueMotionSession session,
  required String motionKey,
  required int saved,
  required int target,
  int branch = 4,
  bool visible = true,
  bool reduceMotion = false,
}) {
  return MediaQuery(
    data: MediaQueryData(disableAnimations: reduceMotion),
    child: MaterialApp(
      home: ValueMotionSessionScope(
        session: session,
        child: ScreenVisitScope(
          activeBranch: visible ? branch : -1,
          shellVisible: true,
          child: AnimatedSavingsProgress(
            motionKey: motionKey,
            branch: branch,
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
    ),
  );
}

void main() {
  group('AnimatedRupiah', () {
    testWidgets('hitung dari 0 sekali per sesi, 600 ms, akhir persis data', (
      tester,
    ) async {
      final session = ValueMotionSession();
      await tester.pumpWidget(
        rupiahHarness(
          session: session,
          motionKey: 'beranda:saldo',
          value: 500000,
        ),
      );

      expect(find.text('Rp0'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Rp0'), findsNothing);
      expect(find.text('Rp500.000'), findsNothing);

      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Rp500.000'), findsOneWidget);

      // Kembali ke menu yang sudah dibuka -> angka diam, tidak dari 0.
      await tester.pumpWidget(
        rupiahHarness(
          session: session,
          motionKey: 'beranda:saldo',
          value: 500000,
          visible: false,
        ),
      );
      await tester.pumpWidget(
        rupiahHarness(
          session: session,
          motionKey: 'beranda:saldo',
          value: 500000,
          visible: true,
        ),
      );
      expect(find.text('Rp500.000'), findsOneWidget);
      expect(find.text('Rp0'), findsNothing);

      // Sesi baru (ganti akun) -> hitung dari 0 lagi.
      await tester.pumpWidget(
        rupiahHarness(
          session: ValueMotionSession(),
          motionKey: 'beranda:saldo',
          value: 500000,
        ),
      );
      expect(find.text('Rp0'), findsOneWidget);
      await settle(tester);
      expect(find.text('Rp500.000'), findsOneWidget);
    });

    testWidgets(
      'nominal berubah saat layar terbuka bergerak dari nilai terakhir',
      (tester) async {
        final session = ValueMotionSession();
        await tester.pumpWidget(
          rupiahHarness(
            session: session,
            motionKey: 'beranda:saldo',
            value: 500000,
          ),
        );
        await settle(tester);
        expect(find.text('Rp500.000'), findsOneWidget);

        await tester.pumpWidget(
          rupiahHarness(
            session: session,
            motionKey: 'beranda:saldo',
            value: 800000,
          ),
        );
        expect(find.text('Rp0'), findsNothing);
        expect(find.text('Rp500.000'), findsOneWidget);
        expect(find.text('Rp800.000'), findsNothing);
        await settle(tester);
        expect(find.text('Rp800.000'), findsOneWidget);
      },
    );

    testWidgets(
      'nominal berubah saat tersembunyi baru bergerak saat terlihat',
      (tester) async {
        final session = ValueMotionSession();
        await tester.pumpWidget(
          rupiahHarness(
            session: session,
            motionKey: 'beranda:saldo',
            value: 500000,
          ),
        );
        await settle(tester);

        await tester.pumpWidget(
          rupiahHarness(
            session: session,
            motionKey: 'beranda:saldo',
            value: 800000,
            visible: false,
          ),
        );
        expect(find.text('Rp500.000'), findsOneWidget);
        expect(find.text('Rp800.000'), findsNothing);

        await tester.pumpWidget(
          rupiahHarness(
            session: session,
            motionKey: 'beranda:saldo',
            value: 800000,
            visible: true,
          ),
        );
        expect(find.text('Rp500.000'), findsOneWidget);
        expect(find.text('Rp800.000'), findsNothing);
        await settle(tester);
        expect(find.text('Rp800.000'), findsOneWidget);
      },
    );

    testWidgets('reduce motion langsung menampilkan nilai akhir', (
      tester,
    ) async {
      await tester.pumpWidget(
        rupiahHarness(
          session: ValueMotionSession(),
          motionKey: 'beranda:saldo',
          value: 500000,
          reduceMotion: true,
        ),
      );
      expect(find.text('Rp500.000'), findsOneWidget);
      expect(find.text('Rp0'), findsNothing);
    });
  });

  group('AnimatedSavingsProgress', () {
    testWidgets('target diam, terkumpul 0 -> data sekali per sesi', (
      tester,
    ) async {
      final session = ValueMotionSession();
      await tester.pumpWidget(
        savingsHarness(
          session: session,
          motionKey: 'target-detail:t1',
          saved: 400000,
          target: 1000000,
        ),
      );

      expect(find.text('SAVED:0'), findsOneWidget);
      expect(find.text('TARGET:1000000'), findsOneWidget);

      await settle(tester);
      expect(find.text('SAVED:400000'), findsOneWidget);
      expect(find.text('TARGET:1000000'), findsOneWidget);

      await tester.pumpWidget(
        savingsHarness(
          session: session,
          motionKey: 'target-detail:t1',
          saved: 400000,
          target: 1000000,
          visible: false,
        ),
      );
      await tester.pumpWidget(
        savingsHarness(
          session: session,
          motionKey: 'target-detail:t1',
          saved: 400000,
          target: 1000000,
          visible: true,
        ),
      );
      expect(find.text('SAVED:400000'), findsOneWidget);
      expect(find.text('SAVED:0'), findsNothing);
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

    testWidgets('pindah tab Nabung -> Beranda angka diam (tanpa replay)', (
      tester,
    ) async {
      await pumpApp(tester);

      await tester.tap(find.text('Nabung'));
      await tester.pump();
      // Lama: expect(find.text('Rp0'), findsWidgets) pada frame pertama.
      // Baru: seluruh kartu Menabung skeleton dulu saat pemuatan pertama;
      // angka target mulai dari 0 tepat setelah skeleton hilang.
      expect(find.byType(SkeletonShimmer), findsWidgets);
      for (
        var i = 0;
        i < 40 && find.byType(SkeletonShimmer).evaluate().isNotEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(find.byType(SkeletonShimmer), findsNothing);
      expect(find.text('Rp0'), findsWidgets);
      await settle(tester);
      expect(find.textContaining('Rp400.000 dari'), findsWidgets);
      expect(find.text('40%'), findsWidgets);

      await tester.tap(find.text('Beranda'));
      await tester.pump();
      expect(find.text('Rp0'), findsNothing);
      expect(find.text('Rp500.000'), findsWidgets);
      expect(find.text('Rp200.000'), findsWidgets);
      expect(find.text('Rp100.000'), findsWidgets);
    });

    testWidgets(
      'masuk & kembali dari detail target: progres hanya sekali dari 0',
      (tester) async {
        await pumpApp(tester);

        await tester.tap(find.text('Nabung'));
        await settle(tester);
        expect(find.textContaining('Rp400.000 dari'), findsWidgets);
        expect(find.text('40%'), findsWidgets);

        await tester.tap(find.text('Liburan').first);
        await tester.pump(const Duration(milliseconds: 16));
        expect(find.text('Rp400.000'), findsNothing);
        await settle(tester);
        expect(find.text('Rp400.000'), findsWidgets);
        expect(find.textContaining('40%'), findsWidgets);

        await tester.binding.handlePopRoute();
        await tester.pump(const Duration(milliseconds: 16));
        // Kartu di Nabung tidak mengulang dari 0 saat kembali.
        expect(find.textContaining('Rp0 dari'), findsNothing);
        expect(find.textContaining('Rp400.000 dari'), findsWidgets);
        expect(find.text('40%'), findsWidgets);
      },
    );

    testWidgets('nominal berubah saat Beranda tertutup: bergerak dari nilai '
        'terakhir ke nilai baru saat Beranda terlihat', (tester) async {
      await pumpApp(tester);
      expect(find.text('Tabungan'), findsOneWidget);

      await tester.tap(find.text('Nabung'));
      await settle(tester);
      await tester.tap(find.text('Liburan').first);
      await settleRoute(tester);

      txApi.totalSavings = 150000;
      await tester.tap(find.text('Setor'));
      await settle(tester);
      await tester.enterText(find.byType(TextFormField).first, '50000');
      await tester.tap(find.text('Simpan setoran'));
      await settleRoute(tester);
      await tester.binding.handlePopRoute();
      await settle(tester);

      expect(
        ValueMotionSessionScope.of(
          tester.element(find.text('Tabungan', skipOffstage: false)),
        ).lastSeen('beranda:tabungan'),
        100000,
      );
      await tester.tap(find.text('Beranda'));
      await tester.pump();
      expect(
        ValueMotionSessionScope.of(
          tester.element(find.text('Tabungan')),
        ).lastSeen('beranda:tabungan'),
        150000,
      );
      expect(find.text('Rp0'), findsNothing);
      expect(find.text('Rp100.000'), findsWidgets);
      expect(find.text('Rp150.000'), findsNothing);
      await settle(tester);
      expect(find.text('Rp150.000'), findsWidgets);
    });
  });
}
