import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/queued_transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/providers/transactions_providers.dart';
import 'package:sukutumbuh_mobile/main.dart';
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

  Future<void> openTab(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await settle(tester);
  }

  testWidgets('App tertutup saat mengirim (sending stale) → dikirim sekali saat dibuka lagi',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    final now = DateTime(2026, 12, 26, 10);
    store.seedQueued(QueuedTransaction(
      id: 'stale-uuid',
      accountUid: 'uid-1',
      type: TransactionType.expense,
      amount: 8000,
      description: 'Kopi tertunda',
      date: '2026-12-26',
      status: QueueStatus.sending,
      attempted: true,
      revision: 2,
      createdAt: now,
      updatedAt: now,
    ));

    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);

    expect(
      txApi.calls.where((call) => call == 'POST /transactions'),
      hasLength(1),
    );
    expect(await store.readQueue('uid-1'), isEmpty);
    expect(txApi.itemsOf('uid-1').single.description, 'Kopi tertunda');
    expect(find.text('Kopi tertunda'), findsWidgets);
    expect(find.text('Menunggu terkirim'), findsNothing);
  });

  testWidgets('Respons hilang setelah server menyimpan → 200 idempoten, PATCH menyelamatkan perubahan lokal',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    const id = 'uuid-sudah-tersimpan';
    final now = DateTime(2026, 12, 26, 10);
    // Server sudah menyimpan isi lama dari percobaan pertama yang responsnya hilang.
    txApi.seedWithId(
      'uid-1',
      TransactionItem(
        id: id,
        type: TransactionType.expense,
        amount: 8000,
        description: 'Kopi lama',
        date: '2026-12-26',
        createdAt: now,
      ),
    );
    store.seedQueued(QueuedTransaction(
      id: id,
      accountUid: 'uid-1',
      type: TransactionType.expense,
      amount: 12000,
      description: 'Kopi diubah',
      date: '2026-12-26',
      status: QueueStatus.pending,
      attempted: true,
      revision: 3,
      createdAt: now,
      updatedAt: now,
    ));

    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);

    expect(txApi.calls, contains('POST /transactions'));
    expect(txApi.calls, contains('PATCH /transactions/$id'));
    expect(txApi.itemsOf('uid-1'), hasLength(1));
    expect(txApi.itemsOf('uid-1').single.amount, 12000);
    expect(txApi.itemsOf('uid-1').single.description, 'Kopi diubah');
    expect(await store.readQueue('uid-1'), isEmpty);
  });

  Future<void> startCreate(
    WidgetTester tester, {
    required String amount,
    required String description,
  }) async {
    await openTab(tester, 'Catat');
    await tester.enterText(field('Nominal (Rp)'), amount);
    await tester.enterText(field('Keterangan'), description);
    // Tap selesai lebih cepat dari _submit() yang tertahan di createGate;
    // item antrean berstatus sending saat POST belum mendapat respons.
    await tester.tap(find.widgetWithText(AppButton, 'Simpan pengeluaran'));
  }

  testWidgets('Ubah dan hapus saat sending ditolak dengan pesan jelas',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    final gate = Completer<void>();
    txApi.createGate = gate;

    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);

    await startCreate(
      tester,
      amount: '15000',
      description: 'Dalam pengiriman',
    );
    await settle(tester);
    final sending = (await store.readQueue('uid-1')).single;
    expect(sending.status, QueueStatus.sending);

    await openTab(tester, 'Riwayat');
    await tester.tap(find.text('Dalam pengiriman').first);
    await settle(tester);
    await tester.tap(find.text('Ubah'));
    await settle(tester);
    await tester.enterText(field('Keterangan'), 'Diubah saat sending');
    await tester.tap(find.widgetWithText(AppButton, 'Simpan pengeluaran'));
    await settle(tester);

    expect(
      find.text('Catatan sedang dikirim, coba sebentar lagi'),
      findsOneWidget,
    );

    gate.complete();
    await settle(tester);

    expect(await store.readQueue('uid-1'), isEmpty);
    expect(
      txApi.itemsOf('uid-1').single.description,
      'Dalam pengiriman',
    );
  });

  testWidgets('Hapus saat sending memberi pesan jelas dan tidak menghilangkan catatan',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    final gate = Completer<void>();
    txApi.createGate = gate;

    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);

    await startCreate(
      tester,
      amount: '6000',
      description: 'Terkunci',
    );
    await settle(tester);
    expect((await store.readQueue('uid-1')).single.status, QueueStatus.sending);

    await openTab(tester, 'Riwayat');
    await tester.tap(find.text('Terkunci').first);
    await settle(tester);
    await tester.tap(find.text('Hapus').first);
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Hapus').last);
    await settle(tester);

    expect(
      find.text('Catatan sedang dikirim, coba sebentar lagi'),
      findsOneWidget,
    );
    expect(location(tester), '/riwayat');

    gate.complete();
    await settle(tester);

    expect(await store.readQueue('uid-1'), isEmpty);
    expect(txApi.itemsOf('uid-1').single.description, 'Terkunci');
  });

  testWidgets('Simpan saat POST ditahan: form langsung selesai, sinkronisasi jalan di belakang',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    final gate = Completer<void>();
    txApi.createGate = gate;

    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);

    await startCreate(
      tester,
      amount: '12000',
      description: 'Ditahan di POST',
    );
    await settle(tester);

    // Form selesai begitu catatan tersimpan lokal, tanpa menunggu POST.
    expect(location(tester), '/');
    expect(txApi.calls.where((c) => c == 'POST /transactions'), hasLength(1));
    final queued = (await store.readQueue('uid-1')).single;
    expect(queued.description, 'Ditahan di POST');
    expect(queued.status, QueueStatus.sending);
    expect(queued.attempted, isTrue);

    gate.complete();
    await settle(tester);
    expect(await store.readQueue('uid-1'), isEmpty);
    expect(txApi.itemsOf('uid-1').single.description, 'Ditahan di POST');
  });

  testWidgets('Snapshot gagal setelah POST sukses → pending dengan attempted, '
      'ringkasan dimuat ulang tidak menghitung saldo dua kali', (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    txApi.seed('uid-1', [
      TransactionItem(
        id: 'tx-gaji',
        type: TransactionType.income,
        amount: 100000,
        description: 'Gaji',
        date: '2026-12-26',
        createdAt: DateTime(2026, 12, 26, 9),
      ),
    ]);

    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await openTab(tester, 'Riwayat');
    await openTab(tester, 'Beranda');
    expect(find.text('Rp100.000'), findsWidgets);

    // POST boleh sukses, tetapi pengambilan snapshot gagal.
    txApi.getSummaryErrorCode = 'network';
    txApi.listErrorCode = 'network';
    await startCreate(
      tester,
      amount: '12000',
      description: 'Kopi tersimpan',
    );
    await settle(tester);

    expect(
      txApi.calls.where((c) => c == 'POST /transactions'),
      hasLength(1),
    );
    expect(txApi.itemsOf('uid-1'), hasLength(2));
    final queued = (await store.readQueue('uid-1')).single;
    expect(queued.status, QueueStatus.pending);
    expect(queued.attempted, isTrue);
    expect(queued.serverConfirmed, isTrue);

    // Ringkasan dimuat ulang dari server (sudah memuat catatan 12000).
    txApi.getSummaryErrorCode = null;
    txApi.listErrorCode = null;
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SukuTumbuhApp)),
    );
    await container
        .read(transactionSummaryControllerProvider.notifier)
        .refresh();
    await settle(tester);

    // Saldo server = 88000; antrean tidak boleh menambah 12000 lagi.
    expect(find.text('Rp88.000'), findsOneWidget);
    expect(find.text('Rp76.000'), findsNothing);
  });
}
