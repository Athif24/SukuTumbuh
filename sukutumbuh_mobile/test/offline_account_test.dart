import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/offline_snapshot.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/queued_transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction_page.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction_summary.dart';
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

  void goOnline() {
    api.getMeErrorCode = null;
    txApi.getSummaryErrorCode = null;
    txApi.listErrorCode = null;
    connectivity.setConnected(true);
  }

  Future<void> openTab(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await settle(tester);
  }

  Future<void> createViaUi(
    WidgetTester tester, {
    required String amount,
    required String description,
  }) async {
    await openTab(tester, 'Catat');
    await tester.enterText(field('Nominal (Rp)'), amount);
    await tester.enterText(field('Keterangan'), description);
    await tester.tap(find.widgetWithText(AppButton, 'Simpan pengeluaran'));
    await settle(tester);
  }

  Future<void> seedCache(String uid, String description) async {
    final now = DateTime(2026, 12, 26);
    final tx = TransactionItem(
      id: 'seed-$uid',
      type: TransactionType.income,
      amount: 50000,
      description: description,
      date: '2026-12-26',
      createdAt: now,
    );
    await store.saveSnapshot(
      uid,
      OfflineSnapshot(
        summary: TransactionSummary(
          totalIncome: 50000,
          totalExpense: 0,
          balance: 50000,
        ),
        recent: [tx],
        historyFirstPage: TransactionPage(items: [tx], nextCursor: null),
        cachedAt: now,
      ),
    );
    await store.enqueue(
      uid: uid,
      id: 'queued-$uid',
      type: TransactionType.expense,
      amount: 5000,
      description: 'Antrean $uid',
      date: '2026-12-26',
      now: now,
    );
    final queued = await store.getQueued(uid, 'queued-$uid');
    store.seedQueued(queued!.copyWith(status: QueueStatus.failed));
  }

  testWidgets('Antrean uid-1 tidak tampil dan tidak terkirim saat uid-2 aktif',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    txApi.seed('uid-1', [
      TransactionItem(
        id: 'tx-1',
        type: TransactionType.income,
        amount: 100000,
        description: 'Gaji',
        date: '2026-12-26',
        createdAt: DateTime(2026, 12, 26, 10),
      ),
    ]);
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await openTab(tester, 'Riwayat');
    await openTab(tester, 'Beranda');

    goOffline();
    await settle(tester);
    await createViaUi(tester, amount: '15000', description: 'Rahasia A');
    expect(await store.readQueue('uid-1'), hasLength(1));

    await auth.signInAs('uid-2', name: 'Budi');
    await settle(tester);
    expect(find.text('Rahasia A'), findsNothing);
    expect(find.text('Offline, data terakhir'), findsOneWidget);
    expect(await store.readQueue('uid-2'), isEmpty);

    final postsBefore = txApi.calls.where((c) => c == 'POST /transactions').length;
    goOnline();
    await settle(tester);
    expect(
      txApi.calls.where((c) => c == 'POST /transactions').length,
      postsBefore,
    );
    expect(find.text('Rahasia A'), findsNothing);
    expect(await store.readQueue('uid-1'), hasLength(1));

    await auth.signInAs('uid-1', name: 'Andi');
    await settle(tester);
    expect(
      txApi.calls.where((c) => c == 'POST /transactions'),
      hasLength(1),
    );
    expect(await store.readQueue('uid-1'), isEmpty);
    await scrollUntilFound(tester, find.text('Rahasia A'));
    expect(find.text('Rahasia A'), findsWidgets);
  });

  testWidgets('Keluar saat antrean belum kosong memberi peringatan dan antrean tetap tersimpan',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await openTab(tester, 'Riwayat');
    await openTab(tester, 'Beranda');
    goOffline();
    await settle(tester);

    await createViaUi(tester, amount: '12000', description: 'Tunda');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
    await tester.pumpAndSettle();
    expect(location(tester), '/profile');

    await scrollUntilFound(tester, find.widgetWithText(AppButton, 'Keluar'));
    await tester.tap(find.widgetWithText(AppButton, 'Keluar'));
    await settle(tester);
    expect(find.text('Antrean belum terkirim'), findsOneWidget);
    expect(
      find.text(
        'Antrean belum terkirim (1 catatan). Keluar? '
        'Antrean tetap tersimpan di HP ini dan akan dikirim saat masuk kembali.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(TextButton, 'Batal'));
    await settle(tester);
    expect(location(tester), '/profile');
    expect(auth.currentFakeUser?.uid, 'uid-1');
    expect(await store.readQueue('uid-1'), hasLength(1));

    await scrollUntilFound(tester, find.widgetWithText(AppButton, 'Keluar'));
    await tester.tap(find.widgetWithText(AppButton, 'Keluar'));
    await settle(tester);
    await tester.tap(find.descendant(
      of: find.byType(AlertDialog),
      matching: find.widgetWithText(FilledButton, 'Keluar'),
    ));
    await settle(tester);
    expect(location(tester), '/login');
    expect(auth.currentFakeUser, isNull);
    expect(await store.readQueue('uid-1'), hasLength(1));
    expect(await store.readSnapshot('uid-1'), isNotNull);

    goOnline();
    await auth.signInAs('uid-1', name: 'Andi');
    await settle(tester);
    expect(
      txApi.calls.where((c) => c == 'POST /transactions'),
      hasLength(1),
    );
    expect(await store.readQueue('uid-1'), isEmpty);
    await scrollUntilFound(tester, find.text('Tunda'));
    expect(find.text('Tunda'), findsWidgets);
  });

  testWidgets('Hapus akun membersihkan cache dan antrean akun tersebut saja',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await openTab(tester, 'Riwayat');
    await openTab(tester, 'Beranda');
    goOffline();
    await settle(tester);
    await createViaUi(tester, amount: '9000', description: 'Akan dihapus');

    await seedCache('uid-2', 'Cache Budi');
    expect(await store.readSnapshot('uid-1'), isNotNull);
    expect(await store.readQueue('uid-1'), hasLength(1));

    await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
    await tester.pumpAndSettle();
    await scrollUntilFound(tester, find.text('Hapus akun'));
    await tester.tap(find.text('Hapus akun'));
    await settle(tester);
    expect(find.text('Hapus Akun?'), findsOneWidget);
    await tester.enterText(field('Sandi'), 'rahasia');
    api.calls.clear();
    await tester.tap(find.widgetWithText(AppButton, 'Hapus Akun').last);
    await settle(tester);

    expect(location(tester), '/login');
    expect(auth.currentFakeUser, isNull);
    expect(api.calls, ['DELETE /me']);
    expect(await store.readSnapshot('uid-1'), isNull);
    expect(await store.readQueue('uid-1'), isEmpty);
    expect(await store.readSnapshot('uid-2'), isNotNull);
    expect(await store.readQueue('uid-2'), hasLength(1));
  });
}
