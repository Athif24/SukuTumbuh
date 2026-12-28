import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_button.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_text_field.dart';

import 'fakes.dart';
import 'widget_test.dart';

final RegExp uuidV4 = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  caseSensitive: false,
);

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

  Future<void> startAction(
    WidgetTester tester,
    String description,
    String action,
  ) async {
    await tester.tap(find.text(description).first);
    await settle(tester);
    await tester.tap(find.text(action).first);
    await settle(tester);
  }

  Future<void> prepareCachedAccount() async {
    await auth.signInAs('uid-1', name: 'Andi');
    txApi.seed('uid-1', [item('tx-seed', 'Gaji', 100000, type: TransactionType.income)]);
  }

  testWidgets(
      'Catatan offline memakai UUID v4, tampil Menunggu terkirim, '
      'masuk saldo, dan tahan saat aplikasi dibuka lagi', (tester) async {
    await prepareCachedAccount();
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await openTab(tester, 'Riwayat');
    await openTab(tester, 'Beranda');

    goOffline();
    await settle(tester);

    await createViaUi(tester, amount: '25000', description: 'Kopi offline');
    expect(location(tester), '/');
    expect(find.text('Offline, data terakhir'), findsOneWidget);
    await scrollUntilFound(tester, find.text('Menunggu terkirim'));
    expect(find.text('Menunggu terkirim'), findsWidgets);
    expect(find.text('Kopi offline'), findsWidgets);
    await scrollToTop(tester);
    expect(find.text('Rp75.000'), findsOneWidget);

    final queue = await store.readQueue('uid-1');
    expect(queue, hasLength(1));
    expect(uuidV4.hasMatch(queue.single.id), isTrue);
    expect(queue.single.status.name, 'pending');
    expect(queue.single.attempted, isFalse);
    expect(txApi.calls, isNot(contains('POST /transactions')));

    // Simulasi app ditutup lalu dibuka lagi dengan store yang sama.
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await scrollUntilFound(tester, find.text('Kopi offline'));
    expect(find.text('Kopi offline'), findsWidgets);
    expect(find.text('Menunggu terkirim'), findsWidgets);
    await scrollToTop(tester);
    expect(find.text('Rp75.000'), findsOneWidget);

    await openTab(tester, 'Riwayat');
    expect(find.text('Menunggu terkirim'), findsWidgets);
    expect(find.text('Kopi offline'), findsWidgets);
  });

  testWidgets('Antrean offline bisa diubah dan dihapus sebelum terkirim',
      (tester) async {
    await prepareCachedAccount();
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await openTab(tester, 'Riwayat');
    await openTab(tester, 'Beranda');
    goOffline();
    await settle(tester);

    await createViaUi(tester, amount: '25000', description: 'Kopi lama');
    await openTab(tester, 'Riwayat');

    await startAction(tester, 'Kopi lama', 'Ubah');
    expect(location(tester), '/transactions/edit');
    await tester.enterText(field('Keterangan'), 'Kopi baru');
    await tester.enterText(field('Nominal (Rp)'), '30000');
    await tester.tap(find.widgetWithText(AppButton, 'Simpan pengeluaran'));
    await settle(tester);

    expect(location(tester), '/riwayat');
    expect(find.text('Kopi baru'), findsWidgets);
    expect(find.text('Kopi lama'), findsNothing);
    final edited = await store.readQueue('uid-1');
    expect(edited.single.description, 'Kopi baru');
    expect(edited.single.amount, 30000);

    await startAction(tester, 'Kopi baru', 'Hapus');
    expect(find.text('Hapus catatan?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Hapus').last);
    await settle(tester);

    expect(find.text('Kopi baru'), findsNothing);
    expect(await store.readQueue('uid-1'), isEmpty);
    expect(txApi.calls, isNot(contains('POST /transactions')));
  });

  testWidgets('Terkirim saat online tepat sekali tanpa saldo dobel',
      (tester) async {
    await prepareCachedAccount();
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await openTab(tester, 'Riwayat');
    await openTab(tester, 'Beranda');
    goOffline();
    await settle(tester);

    await createViaUi(tester, amount: '12000', description: 'Roti');
    expect(find.text('Rp88.000'), findsOneWidget);

    goOnline();
    await settle(tester);

    expect(
      txApi.calls.where((call) => call == 'POST /transactions'),
      hasLength(1),
    );
    expect(await store.readQueue('uid-1'), isEmpty);
    expect(find.text('Menunggu terkirim'), findsNothing);
    await scrollUntilFound(tester, find.text('Roti'));
    expect(find.text('Roti'), findsWidgets);
    await scrollToTop(tester);
    expect(find.text('Rp88.000'), findsOneWidget);
    expect(
      txApi.calls.where((call) => call == 'GET /transactions/summary').length,
      greaterThan(1),
    );
  });

  testWidgets('400 menandai Gagal, tidak hambat antrean lain, dan bisa diperbaiki',
      (tester) async {
    await prepareCachedAccount();
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await openTab(tester, 'Riwayat');
    await openTab(tester, 'Beranda');
    goOffline();
    await settle(tester);

    await createViaUi(tester, amount: '10000', description: 'Baik');
    await createViaUi(tester, amount: '7000', description: 'Salah');
    final badId = (await store.readQueue('uid-1'))
        .firstWhere((e) => e.description == 'Salah')
        .id;
    txApi.createErrorCodeFor = (id) => id == badId ? '400' : null;
    goOnline();
    await settle(tester);

    await scrollUntilFound(tester, find.text('Gagal: Bad Request'));
    expect(find.text('Gagal: Bad Request'), findsWidgets);
    expect(find.text('Menunggu terkirim'), findsNothing);
    await scrollToTop(tester);
    expect(find.text('1 catatan gagal belum dihitung ke saldo. Perbaiki atau hapus di Riwayat.'),
        findsOneWidget);
    // Opsi A: item gagal (7000) tidak masuk saldo; hanya 'Baik' (10000).
    expect(find.text('Rp90.000'), findsOneWidget);
    expect(await store.readQueue('uid-1'), hasLength(1));

    txApi.createErrorCodeFor = null;
    await openTab(tester, 'Riwayat');
    await startAction(tester, 'Salah', 'Perbaiki');
    expect(location(tester), '/transactions/edit');
    await tester.enterText(field('Keterangan'), 'Salah diperbaiki');
    await tester.tap(find.widgetWithText(AppButton, 'Simpan pengeluaran'));
    await settle(tester);

    expect(await store.readQueue('uid-1'), isEmpty);
    expect(find.text('Gagal: Bad Request'), findsNothing);
    expect(find.text('Salah diperbaiki'), findsWidgets);
    expect(
      txApi.calls.where((call) => call == 'POST /transactions'),
      hasLength(3),
    );
  });

  testWidgets('409 gagal dan perbaikan wajib memakai UUID baru',
      (tester) async {
    await prepareCachedAccount();
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await openTab(tester, 'Riwayat');
    await openTab(tester, 'Beranda');
    goOffline();
    await settle(tester);

    await createViaUi(tester, amount: '5000', description: 'Conflict');
    final conflictId = (await store.readQueue('uid-1')).single.id;
    txApi.seedWithId(
      'uid-lain',
      item(conflictId, 'Milik akun lain', 9000),
    );
    goOnline();
    await settle(tester);

    expect(find.text('1 catatan gagal belum dihitung ke saldo. Perbaiki atau hapus di Riwayat.'),
        findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Gagal: Conflict'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester);
    expect(find.text('Gagal: Conflict'), findsWidgets);
    final failed = (await store.readQueue('uid-1')).single;
    expect(failed.id, conflictId);
    expect(failed.failureKind?.name, 'conflict');

    await openTab(tester, 'Riwayat');
    await startAction(tester, 'Conflict', 'Perbaiki');
    await tester.tap(find.widgetWithText(AppButton, 'Simpan pengeluaran'));
    await settle(tester);

    final queue = await store.readQueue('uid-1');
    expect(queue, isEmpty);
    final created = txApi.calls.where((call) => call == 'POST /transactions').toList();
    // POST pertama dengan conflictId, POST kedua setelah diperbaiki memakai UUID baru.
    expect(created, hasLength(2));
    final postedIds = <String>{
      for (final e in txApi.itemsOf('uid-1')) e.id,
    };
    expect(postedIds.contains(conflictId), isFalse);
    expect(postedIds.length, 2); // tx-seed + catatan baru
  });
}
