import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/providers/transactions_providers.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_button.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_text_field.dart';
import 'package:sukutumbuh_mobile/shared/widgets/skeleton_shimmer.dart';

import 'fakes.dart';
import 'widget_test.dart';

ProviderContainer containerOf(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));

Finder field(String label) => find.descendant(
      of: find.byWidgetPredicate(
        (widget) => widget is AppTextField && widget.label == label,
      ),
      matching: find.byType(EditableText),
    ).last;

List<TransactionItem> seedItems(int count) => List.generate(count, (i) {
      final number = i + 1;
      return TransactionItem(
        id: 'tx-$number',
        type: number.isEven ? TransactionType.income : TransactionType.expense,
        amount: number * 1000,
        description: 'Item $number',
        date: '2026-12-25',
        createdAt: DateTime(2026, 12, 25, 0, 0, number),
      );
    });

bool isFirstListRequest(TransactionsListCall call) =>
    call.type == null && call.limit == 20 && call.cursor == null;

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

  Future<void> pumpSettled(WidgetTester tester) async {
    await settle(tester);
    await settle(tester);
  }

  Future<void> openTab(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await pumpSettled(tester);
  }

  group('Race condition generasi request', () {
    testWidgets('Ganti filter saat load menahan respons lama', (tester) async {
      await auth.signInAs('uid-1', name: 'Andi');
      txApi.seed('uid-1', seedItems(25));
      final oldGate = Completer<void>();
      txApi.listGates.add(
        GatedRequest(oldGate, where: isFirstListRequest),
      );

      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await pumpSettled(tester);
      await openTab(tester, 'Riwayat');

      // Lama: expect(find.text('Memuat riwayat...'), findsOneWidget);
      // Baru: teks loading dihapus; status loading ditandai 3 kartu skeleton.
      expect(find.byType(SkeletonShimmer), findsNWidgets(3));
      await openTab(tester, 'Masuk');

      expect(find.text('Item 24'), findsWidgets);
      expect(find.text('Item 25'), findsNothing);

      oldGate.complete();
      await pumpSettled(tester);

      expect(find.text('Item 25'), findsNothing);
      expect(find.text('Item 24'), findsWidgets);
      expect(containerOf(tester).read(transactionsListControllerProvider).error,
          isNull);
    });

    testWidgets('Ganti filter saat loadMore tidak menempelkan item lama',
        (tester) async {
      await auth.signInAs('uid-1', name: 'Andi');
      txApi.seed('uid-1', seedItems(25));
      final moreGate = Completer<void>();

      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await pumpSettled(tester);
      await openTab(tester, 'Riwayat');

      expect(find.text('Item 25'), findsWidgets);
      txApi.listGates.add(
        GatedRequest(moreGate, where: (call) => call.cursor != null),
      );
      containerOf(tester).read(transactionsListControllerProvider.notifier).loadMore();
      await pumpSettled(tester);

      expect(
        containerOf(tester).read(transactionsListControllerProvider).isLoadingMore,
        isTrue,
      );

      await openTab(tester, 'Masuk');
      expect(find.text('Item 24'), findsWidgets);
      expect(find.text('Item 5'), findsNothing);

      moreGate.complete();
      await pumpSettled(tester);

      expect(find.text('Item 5'), findsNothing);
      expect(find.text('Item 24'), findsWidgets);
      final state = containerOf(tester).read(transactionsListControllerProvider);
      expect(state.isLoadingMore, isFalse);
      expect(state.error, isNull);
      expect(state.items.every((e) => e.isIncome), isTrue);
    });

    testWidgets('Ganti akun saat loading tidak menampilkan data lama',
        (tester) async {
      await auth.signInAs('uid-1', name: 'Andi');
      txApi.seed('uid-1', seedItems(3));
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
      final oldGate = Completer<void>();
      final newGate = Completer<void>();
      txApi.listGates.add(
        GatedRequest(
          oldGate,
          where: (c) => c.uid == 'uid-1' && isFirstListRequest(c),
        ),
      );
      txApi.listGates.add(
        GatedRequest(
          newGate,
          where: (c) => c.uid == 'uid-2' && isFirstListRequest(c),
          persistent: true,
        ),
      );

      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await pumpSettled(tester);
      await openTab(tester, 'Riwayat');

      // Lama: expect(find.text('Memuat riwayat...'), findsOneWidget);
      // Baru: teks loading dihapus; status loading ditandai 3 kartu skeleton.
      expect(find.byType(SkeletonShimmer), findsNWidgets(3));
      await auth.signInAs('uid-2', name: 'Budi');
      await pumpSettled(tester);

      // Request akun baru harus benar-benar dikirim walau request lama berjalan.
      expect(
        txApi.calls.where((c) => c == 'GET /transactions?type=all&limit=20'),
        hasLength(greaterThanOrEqualTo(2)),
      );
      var listState = containerOf(tester).read(transactionsListControllerProvider);
      expect(listState.isLoading, isTrue);
      expect(listState.items, isEmpty);

      oldGate.complete();
      await pumpSettled(tester);

      listState = containerOf(tester).read(transactionsListControllerProvider);
      expect(listState.items, isEmpty);
      expect(listState.isLoading, isTrue);

      newGate.complete();
      await pumpSettled(tester);

      listState = containerOf(tester).read(transactionsListControllerProvider);
      expect(listState.isLoading, isFalse);
      expect(listState.items.map((e) => e.description), ['Teh baru']);
    });

    testWidgets('Mutasi saat loading tidak ditimpa respons lama', (tester) async {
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
      final summaryGate = Completer<void>();
      final recentGate = Completer<void>();
      final listGate = Completer<void>();
      txApi.summaryGates.add(summaryGate);
      txApi.listGates.add(
        GatedRequest(
          recentGate,
          where: (call) =>
              call.type == null && call.limit == 5 && call.cursor == null,
        ),
      );
      txApi.listGates.add(GatedRequest(listGate, where: isFirstListRequest));

      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await pumpSettled(tester);
      await openTab(tester, 'Riwayat');
      await openTab(tester, 'Catat');

      await tester.enterText(field('Nominal (Rp)'), '5000');
      await tester.enterText(field('Keterangan'), 'Teh baru');
      await tester.tap(find.text('Pemasukan'));
      await pumpSettled(tester);
      await tester.tap(find.widgetWithText(AppButton, 'Simpan pemasukan'));
      await tester.pump(const Duration(milliseconds: 500));
      await pumpSettled(tester);

      await scrollUntilFound(tester, find.text('Teh baru'));
      expect(find.text('Teh baru'), findsWidgets);
      await scrollUntilFound(tester, find.text('-Rp7.000'));
      expect(find.text('-Rp7.000'), findsWidgets);

      txApi.getSummaryErrorCode = '500';
      txApi.listErrorCode = '500';
      summaryGate.complete();
      recentGate.complete();
      listGate.complete();
      await pumpSettled(tester);

      await scrollUntilFound(tester, find.text('Teh baru'));
      expect(find.text('Teh baru'), findsWidgets);
      await scrollUntilFound(tester, find.text('-Rp7.000'));
      expect(find.text('-Rp7.000'), findsWidgets);
      expect(find.text('Coba Lagi'), findsNothing);
      expect(containerOf(tester).read(transactionsListControllerProvider).error,
          isNull);
    });

    testWidgets('Respons lama tidak mengubah flag loading request baru',
        (tester) async {
      await auth.signInAs('uid-1', name: 'Andi');
      txApi.seed('uid-1', seedItems(25));
      final oldGate = Completer<void>();
      final newGate = Completer<void>();
      txApi.listGates.add(GatedRequest(oldGate, where: isFirstListRequest));
      txApi.listGates.add(GatedRequest(newGate, where: isFirstListRequest));

      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await pumpSettled(tester);
      await openTab(tester, 'Riwayat');

      containerOf(tester).read(transactionsListControllerProvider.notifier).refresh();
      await pumpSettled(tester);

      txApi.listErrorCode = '500';
      oldGate.complete();
      await pumpSettled(tester);

      final midState = containerOf(tester).read(transactionsListControllerProvider);
      expect(midState.isLoading, isTrue);
      expect(midState.error, isNull);

      txApi.listErrorCode = null;
      newGate.complete();
      await pumpSettled(tester);

      final finalState =
          containerOf(tester).read(transactionsListControllerProvider);
      expect(finalState.isLoading, isFalse);
      expect(finalState.error, isNull);
      expect(finalState.items, hasLength(20));
      expect(find.text('Item 25'), findsWidgets);
    });
  });
}
