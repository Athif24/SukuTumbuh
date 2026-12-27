import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/offline_snapshot.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction_summary.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_card.dart';

import 'fakes.dart';
import 'widget_test.dart';

String amountInCard(WidgetTester tester, String label) {
  final card = find.ancestor(
    of: find.text(label),
    matching: find.byType(AppCard),
  );
  final texts = tester
      .widgetList<Text>(find.descendant(of: card, matching: find.byType(Text)))
      .map((e) => e.data)
      .where((e) => e != null && e.startsWith('Rp'))
      .toList();
  return texts.single!;
}

void main() {
  group('OfflineSnapshot summary.totalSavings', () {
    test('round-trip toJson -> fromJson mempertahankan totalSavings', () {
      final now = DateTime(2026, 12, 27, 10);
      final snapshot = OfflineSnapshot(
        summary: const TransactionSummary(
          totalIncome: 850000,
          totalExpense: 10000,
          totalSavings: 10000,
          balance: 830000,
        ),
        cachedAt: now,
      );

      final restored = OfflineSnapshot.fromJson(
        jsonDecode(jsonEncode(snapshot.toJson())) as Map<String, dynamic>,
      );

      expect(restored.summary!.totalIncome, 850000);
      expect(restored.summary!.totalExpense, 10000);
      expect(restored.summary!.totalSavings, 10000);
      expect(restored.summary!.balance, 830000);
      expect(restored.cachedAt, now);
    });

    test('cache lama tanpa key totalSavings menurunkannya dari income - expense - balance',
        () {
      final legacy = OfflineSnapshot.fromJson(<String, dynamic>{
        'summary': <String, dynamic>{
          'totalIncome': 850000,
          'totalExpense': 10000,
          'balance': 830000,
        },
        'cachedAt': '2026-12-27T10:00:00.000',
      });

      expect(legacy.summary!.totalIncome, 850000);
      expect(legacy.summary!.totalExpense, 10000);
      expect(legacy.summary!.totalSavings, 10000);
      expect(legacy.summary!.balance, 830000);
    });
  });

  testWidgets('app dibuka ulang saat offline: Beranda & Nabung tampilkan Tabungan dan Saldo sama seperti online',
      (tester) async {
    final auth = FakeAuthGateway();
    final api = FakeProfileApi(auth);
    final txApi = FakeTransactionsApi(auth)..totalSavings = 10000;
    final savingsApi = FakeSavingsApi(auth);
    final store = FakeOfflineStore();
    final connectivity = FakeConnectivityGateway(connected: true);
    addTearDown(auth.dispose);
    addTearDown(connectivity.dispose);

    await auth.signInAs('uid-1', name: 'Andi');
    txApi.seed('uid-1', [
      TransactionItem(
        id: 'tx-1',
        type: TransactionType.income,
        amount: 850000,
        description: 'Gaji',
        date: '2026-12-26',
        createdAt: DateTime(2026, 12, 26),
      ),
      TransactionItem(
        id: 'tx-2',
        type: TransactionType.expense,
        amount: 10000,
        description: 'Makan',
        date: '2026-12-26',
        createdAt: DateTime(2026, 12, 26, 0, 0, 1),
      ),
    ]);

    // Fase 1: online, muat summary dari server lalu simpan ke cache.
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity, savingsApi),
    );
    await settle(tester);

    expect(find.text('Saldo tersedia'), findsOneWidget);
    expect(amountInCard(tester, 'Saldo tersedia'), 'Rp830.000');
    expect(find.text('Tabungan (terpisah)'), findsOneWidget);
    expect(amountInCard(tester, 'Tabungan (terpisah)'), 'Rp10.000');

    // Fase 2: simulasi app dimatikan & dibuka ulang — buang ProviderScope
    // dengan pump widget kosong, matikan koneksi (transaksi + tabungan),
    // lalu pump aplikasi lagi memakai FakeOfflineStore yang sama.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    connectivity.setConnected(false);
    txApi.getSummaryErrorCode = 'network';
    txApi.listErrorCode = 'network';
    savingsApi.getTargetsErrorCode = 'network';

    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity, savingsApi),
    );
    await settle(tester);

    expect(find.text('Offline, data terakhir'), findsWidgets);
    expect(find.text('Saldo tersedia'), findsOneWidget);
    expect(amountInCard(tester, 'Saldo tersedia'), 'Rp830.000');
    expect(find.text('Tabungan (terpisah)'), findsOneWidget);
    expect(amountInCard(tester, 'Tabungan (terpisah)'), 'Rp10.000');

    // Tab Nabung juga menampilkan Total tabungan yang sama seperti saat online.
    await tester.tap(find.text('Nabung'));
    await settle(tester);

    expect(find.text('Menabung'), findsOneWidget);
    expect(find.text('Total tabungan'), findsOneWidget);
    expect(amountInCard(tester, 'Total tabungan'), 'Rp10.000');
  });
}
