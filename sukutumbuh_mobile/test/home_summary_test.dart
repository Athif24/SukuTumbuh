import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/features/auth/screens/login_screen.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_card.dart';
import 'package:sukutumbuh_mobile/shared/widgets/skeleton_shimmer.dart';

import 'fakes.dart';
import 'widget_test.dart';

Finder cardWithLabel(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byType(AppCard),
    );

Color labelColorOf(WidgetTester tester, Finder card, String label) {
  return tester
      .widget<Text>(find.descendant(of: card, matching: find.text(label)))
      .style!
      .color!;
}

Color amountColorOf(WidgetTester tester, Finder card, String amount) {
  return tester
      .widget<Text>(find.descendant(of: card, matching: find.text(amount)))
      .style!
      .color!;
}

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

  testWidgets('Summary loading tampil "—", bukan Rp0; Rp0 hanya dari server',
      (tester) async {
    final gate = Completer<void>();
    txApi.summaryGates.add(gate);
    await auth.signInAs('uid-1', name: 'Andi');

    await tester.pumpWidget(buildTestApp(auth, api, txApi));
    await settle(tester);

    // Lama: expect(find.text('—'), findsNWidgets(4)); → expect(find.byType(SkeletonShimmer), findsNWidgets(4));
    // Baru: seluruh kartu Beranda (3 ringkasan + Tabungan + rata-rata + 3 Catatan terbaru) skeleton bersamaan.
    expect(find.byType(SkeletonShimmer), findsNWidgets(8));
    expect(find.text('—'), findsNothing);
    expect(find.text('Rp0'), findsNothing);

    gate.complete();
    await settle(tester);

    expect(find.text('—'), findsNothing);
    expect(find.text('Rp0'), findsNWidgets(4));
  });

  testWidgets('Summary gagal tetap tampil "—", bukan Rp0', (tester) async {
    txApi.getSummaryErrorCode = '500';
    await auth.signInAs('uid-1', name: 'Andi');

    await tester.pumpWidget(buildTestApp(auth, api, txApi));
    await settle(tester);

    expect(find.text('—'), findsNWidgets(4));
    expect(find.text('Rp0'), findsNothing);
    expect(find.byType(ErrorBanner), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Warna kartu Saldo, Pemasukan, dan Pengeluaran sesuai desain',
      (tester) async {
    txApi.seed('uid-1', [
      TransactionItem(
        id: 'tx-1',
        type: TransactionType.income,
        amount: 10000,
        description: 'Penjualan',
        date: '2026-12-25',
        createdAt: DateTime(2026, 12, 25),
      ),
      TransactionItem(
        id: 'tx-2',
        type: TransactionType.expense,
        amount: 3000,
        description: 'Teh',
        date: '2026-12-25',
        createdAt: DateTime(2026, 12, 25, 0, 0, 1),
      ),
    ]);
    await auth.signInAs('uid-1', name: 'Andi');

    await tester.pumpWidget(buildTestApp(auth, api, txApi));
    await settle(tester);

    final saldo = cardWithLabel('Saldo tersedia');
    final pemasukan = cardWithLabel('Pemasukan');
    final pengeluaran = cardWithLabel('Pengeluaran');

    expect(tester.widget<AppCard>(saldo).color, const Color(0xFF1B4D2E));
    expect(labelColorOf(tester, saldo, 'Saldo tersedia'), Colors.white);
    expect(amountColorOf(tester, saldo, 'Rp7.000'), Colors.white);

    expect(tester.widget<AppCard>(pemasukan).color, const Color(0xFFFFFDF9));
    expect(labelColorOf(tester, pemasukan, 'Pemasukan'),
        const Color(0xFF3B281E));
    expect(amountColorOf(tester, pemasukan, 'Rp10.000'),
        const Color(0xFF1B4D2E));

    expect(tester.widget<AppCard>(pengeluaran).color, const Color(0xFFFFFDF9));
    expect(labelColorOf(tester, pengeluaran, 'Pengeluaran'),
        const Color(0xFF3B281E));
    expect(amountColorOf(tester, pengeluaran, 'Rp3.000'),
        const Color(0xFFC84B31));
  });

  testWidgets('Summary dan recent gagal: satu error + satu Coba Lagi untuk keduanya',
      (tester) async {
    txApi.getSummaryErrorCode = '500';
    txApi.listErrorCode = '500';
    await auth.signInAs('uid-1', name: 'Andi');

    await tester.pumpWidget(buildTestApp(auth, api, txApi));
    await settle(tester);
    await scrollUntilFound(tester, find.byType(ErrorBanner));

    expect(find.byType(ErrorBanner), findsOneWidget);
    expect(find.text('Gagal menghubungi server. Coba lagi nanti'), findsOneWidget);
    await scrollUntilFound(
      tester,
      find.widgetWithText(OutlinedButton, 'Coba Lagi'),
    );
    expect(find.widgetWithText(OutlinedButton, 'Coba Lagi'), findsOneWidget);
    expect(find.text('Belum ada catatan'), findsNothing);
    expect(find.text('—'), findsNWidgets(4));

    final summaryBefore =
        txApi.calls.where((c) => c == 'GET /transactions/summary').length;
    final recentBefore =
        txApi.calls.where((c) => c == 'GET /transactions?type=all&limit=5').length;
    expect(summaryBefore, 1);
    expect(recentBefore, 1);

    txApi.getSummaryErrorCode = null;
    txApi.listErrorCode = null;
    txApi.seed('uid-1', [
      TransactionItem(
        id: 'tx-1',
        type: TransactionType.income,
        amount: 10000,
        description: 'Kopi',
        date: '2026-12-25',
        createdAt: DateTime(2026, 12, 25),
      ),
    ]);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Coba Lagi'));
    await settle(tester);

    expect(find.byType(ErrorBanner), findsNothing);
    expect(find.widgetWithText(OutlinedButton, 'Coba Lagi'), findsNothing);
    expect(
      txApi.calls.where((c) => c == 'GET /transactions/summary').length,
      summaryBefore + 1,
    );
    expect(
      txApi.calls.where((c) => c == 'GET /transactions?type=all&limit=5').length,
      recentBefore + 1,
    );
    await scrollUntilFound(tester, find.text('Kopi'));
    expect(find.text('Kopi'), findsWidgets);
    expect(find.text('Rp10.000'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Hanya recent gagal: satu error, tanpa crash atau empty state',
      (tester) async {
    txApi.listErrorCode = '500';
    await auth.signInAs('uid-1', name: 'Andi');

    await tester.pumpWidget(buildTestApp(auth, api, txApi));
    await settle(tester);
    await scrollUntilFound(tester, find.byType(ErrorBanner));

    expect(find.byType(ErrorBanner), findsOneWidget);
    await scrollUntilFound(
      tester,
      find.widgetWithText(OutlinedButton, 'Coba Lagi'),
    );
    expect(find.widgetWithText(OutlinedButton, 'Coba Lagi'), findsOneWidget);
    expect(find.text('Belum ada catatan'), findsNothing);
    expect(find.text('Rp0'), findsNWidgets(4));
    expect(tester.takeException(), isNull);
  });
}
