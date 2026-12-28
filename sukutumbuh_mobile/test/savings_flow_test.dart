import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/features/savings/models/queued_savings.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_entry.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_target.dart';
import 'package:sukutumbuh_mobile/features/savings/providers/savings_providers.dart';
import 'package:sukutumbuh_mobile/features/savings/screens/savings_target_detail_screen.dart';
import 'package:sukutumbuh_mobile/features/savings/utils/savings_format.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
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

TransactionItem income(int amount) => TransactionItem(
      id: 'tx-income',
      type: TransactionType.income,
      amount: amount,
      description: 'Penjualan',
      date: '2026-12-27',
      createdAt: DateTime(2026, 12, 27),
    );

SavingsTarget target(String id, String name, int targetAmount) =>
    SavingsTarget(
      id: id,
      name: name,
      targetAmount: targetAmount,
      savedAmount: 0,
      createdAt: DateTime(2026, 12, 27),
    );

SavingsEntry entry(
  String id,
  String targetId,
  SavingsEntryType type,
  int amount, {
  String note = '',
}) =>
    SavingsEntry(
      id: id,
      targetId: targetId,
      type: type,
      amount: amount,
      note: note,
      date: '2026-12-27',
      createdAt: DateTime(2026, 12, 27, 10),
    );

/// Menunggu transisi rute selesai sebelum mengetuk layar berikutnya.
Future<void> settleRoute(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await settle(tester);
}

Future<void> popRoute(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Kembali'));
  await settleRoute(tester);
}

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
    savingsApi.getTargetsErrorCode = 'network';
    savingsApi.listEntriesErrorCode = 'network';
  }

  void goOnline() {
    api.getMeErrorCode = null;
    txApi.getSummaryErrorCode = null;
    txApi.listErrorCode = null;
    savingsApi.getTargetsErrorCode = null;
    savingsApi.listEntriesErrorCode = null;
    connectivity.setConnected(true);
  }

  Future<void> openTab(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await settle(tester);
  }

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity, savingsApi),
    );
    await settle(tester);
  }

  Future<void> createTargetViaUi(
    WidgetTester tester,
    String name,
    String amount,
  ) async {
    await openTab(tester, 'Nabung');
    await tester.tap(find.widgetWithText(AppButton, 'Buat target baru'));
    await settle(tester);
    await tester.enterText(field('Nama target'), name);
    await tester.enterText(field('Nominal target (Rp)'), amount);
    await tester.tap(find.widgetWithText(AppButton, 'Buat target'));
    await settleRoute(tester);
  }

  Future<void> createEntryViaUi(
    WidgetTester tester, {
    required String label,
    required String amount,
    String? note,
  }) async {
    await tester.tap(find.widgetWithText(AppButton, label));
    await settle(tester);
    await tester.enterText(field('Nominal (Rp)'), amount);
    if (note != null) await tester.enterText(field('Keterangan (opsional)'), note);
    await tester.tap(find.widgetWithText(
      AppButton,
      label == 'Setor' ? 'Simpan setoran' : 'Simpan penarikan',
    ));
    await settleRoute(tester);
  }

  testWidgets('Online: buat target, setor, progres & kartu Beranda',
      (tester) async {
    txApi.seed('uid-1', [income(1000000)]);
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    await createTargetViaUi(tester, 'Liburan', '1000000');
    expect(find.text('Liburan'), findsWidgets);
    expect(find.text('0%'), findsOneWidget);
    expect(find.text('Rp0 dari Rp1.000.000'), findsOneWidget);
    expect(savingsApi.targetsOf('uid-1'), hasLength(1));

    await tester.tap(find.text('Liburan').first);
    await settleRoute(tester);
    txApi.totalSavings = 300000;
    await createEntryViaUi(
      tester,
      label: 'Setor',
      amount: '300000',
      note: 'Gajian',
    );

    expect(find.text('Terkumpul'), findsOneWidget);
    expect(find.text('Rp300.000'), findsWidgets);
    expect(find.textContaining('30%'), findsOneWidget);
    expect(find.text('Kurang Rp700.000 lagi'), findsOneWidget);
    expect(find.text('Gajian'), findsOneWidget);
    expect(savingsApi.entriesOf('uid-1', savingsApi.targetsOf('uid-1').single.id),
        hasLength(1));

    await popRoute(tester);
    await openTab(tester, 'Beranda');
    expect(find.text('Tabungan (terpisah)'), findsOneWidget);
    expect(find.text('Rp300.000'), findsWidgets);
    expect(find.text('Rp700.000'), findsWidgets);
  });

  testWidgets('Validasi tarik melebihi tabungan terkumpul', (tester) async {
    txApi.seed('uid-1', [income(1000000)]);
    savingsApi.seedTarget('uid-1', target('t-1', 'Liburan', 1000000));
    savingsApi.seedEntry(
      'uid-1',
      entry('e-1', 't-1', SavingsEntryType.deposit, 300000),
    );
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    await openTab(tester, 'Nabung');
    await tester.tap(find.text('Liburan').first);
    await settleRoute(tester);
    await tester.tap(find.widgetWithText(AppButton, 'Tarik'));
    await settleRoute(tester);

    await tester.enterText(field('Nominal (Rp)'), '400000');
    await tester.tap(find.widgetWithText(AppButton, 'Simpan penarikan'));
    await settle(tester);
    expect(find.text('Melebihi tabungan terkumpul'), findsOneWidget);
    expect(await store.readSavingsQueue('uid-1'), isEmpty);

    await tester.enterText(field('Nominal (Rp)'), '100000');
    await tester.tap(find.widgetWithText(AppButton, 'Simpan penarikan'));
    await settleRoute(tester);
    expect(find.text('Rp200.000'), findsWidgets);
    expect(
      savingsApi.savedAmountOf('uid-1', 't-1'),
      200000,
    );
  });

  testWidgets('Setor melebihi saldo tersedia meminta konfirmasi',
      (tester) async {
    txApi.seed('uid-1', [income(50000)]);
    savingsApi.seedTarget('uid-1', target('t-1', 'Liburan', 1000000));
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    await openTab(tester, 'Nabung');
    await tester.tap(find.text('Liburan').first);
    await settleRoute(tester);
    await tester.tap(find.widgetWithText(AppButton, 'Setor'));
    await settleRoute(tester);
    await tester.enterText(field('Nominal (Rp)'), '100000');
    await tester.tap(find.widgetWithText(AppButton, 'Simpan setoran'));
    await settle(tester);

    expect(find.text('Saldo tersedia kurang'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Batal'));
    await settle(tester);
    expect(await store.readSavingsQueue('uid-1'), isEmpty);

    await tester.tap(find.widgetWithText(AppButton, 'Simpan setoran'));
    await settle(tester);
    txApi.totalSavings = 100000;
    await tester.tap(find.widgetWithText(FilledButton, 'Lanjutkan'));
    await settleRoute(tester);
    expect(await store.readSavingsQueue('uid-1'), isEmpty);
    expect(savingsApi.savedAmountOf('uid-1', 't-1'), 100000);

    await popRoute(tester);
    await openTab(tester, 'Beranda');
    expect(find.text('-Rp50.000'), findsWidgets);
  });

  testWidgets('Hapus setoran dan hapus target dengan konfirmasi',
      (tester) async {
    txApi.seed('uid-1', [income(500000)]);
    savingsApi.seedTarget('uid-1', target('t-1', 'Liburan', 1000000));
    savingsApi.seedEntry(
      'uid-1',
      entry('e-1', 't-1', SavingsEntryType.deposit, 100000, note: 'Gajian'),
    );
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    await openTab(tester, 'Nabung');
    expect(find.text('Liburan'), findsWidgets);
    await tester.tap(find.text('Liburan').first);
    await settleRoute(tester);
    await tester.tap(find.text('Gajian'));
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Hapus'));
    await settle(tester);
    expect(find.text('Hapus entri?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Hapus'));
    await settle(tester);
    expect(savingsApi.entriesOf('uid-1', 't-1'), isEmpty);

    await tester.tap(find.byTooltip('Hapus target'));
    await settle(tester);
    expect(find.text('Hapus target?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Hapus'));
    await settleRoute(tester);
    expect(savingsApi.targetsOf('uid-1'), isEmpty);
    expect(find.text('Belum ada target'), findsOneWidget);
  });

  testWidgets('Offline: target & setoran ke target antrean terkirim sekali',
      (tester) async {
    txApi.seed('uid-1', [income(1000000)]);
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);
    await openTab(tester, 'Nabung');

    goOffline();
    await settle(tester);
    await createTargetViaUi(tester, 'Laptop', '2000000');
    expect(find.text('Menunggu terkirim'), findsWidgets);

    await tester.tap(find.text('Laptop').first);
    await settleRoute(tester);
    await createEntryViaUi(tester, label: 'Setor', amount: '150000');
    expect(find.text('Menunggu terkirim'), findsWidgets);
    expect(find.text('Rp150.000'), findsWidgets);

    await popRoute(tester);
    expect(find.text('Total tabungan'), findsOneWidget);
    expect(find.text('Rp150.000'), findsWidgets);
    expect(await store.readSavingsQueue('uid-1'), hasLength(2));

    goOnline();
    await settle(tester);
    expect(await store.readSavingsQueue('uid-1'), isEmpty);
    expect(savingsApi.targetsOf('uid-1'), hasLength(1));
    final savedTarget = savingsApi.targetsOf('uid-1').single;
    expect(savedTarget.name, 'Laptop');
    expect(savingsApi.entriesOf('uid-1', savedTarget.id), hasLength(1));
    expect(savingsApi.savedAmountOf('uid-1', savedTarget.id), 150000);
  });

  testWidgets('Detail target yang sudah tidak ada menampilkan '
      '"Target tidak ditemukan"', (tester) async {
    txApi.seed('uid-1', [income(1000000)]);
    savingsApi.seedTarget('uid-1', target('t-1', 'Liburan', 1000000));
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    await openTab(tester, 'Nabung');
    await tester.tap(find.text('Liburan').first);
    await settleRoute(tester);
    expect(find.text('Terkumpul'), findsOneWidget);

    // Target dihapus dari server (mis. perangkat lain), lalu layar dimuat ulang.
    await savingsApi.deleteTarget('t-1');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SavingsTargetDetailScreen)),
    );
    await container.read(savingsViewControllerProvider.notifier).load(force: true);
    await settleRoute(tester);
    expect(find.text('Target tidak ditemukan'), findsOneWidget);
  });

  testWidgets('Online: ubah nama/nominal target server lewat PATCH & refresh '
      'cache', (tester) async {
    txApi.seed('uid-1', [income(1000000)]);
    savingsApi.seedTarget('uid-1', target('t-1', 'Liburan', 1000000));
    savingsApi.seedEntry(
      'uid-1',
      entry('e-1', 't-1', SavingsEntryType.deposit, 300000),
    );
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    await openTab(tester, 'Nabung');
    await tester.tap(find.text('Liburan').first);
    await settleRoute(tester);
    await tester.tap(find.text('Ubah target'));
    await settleRoute(tester);

    expect(find.text('Ubah Target'), findsWidgets);
    await tester.enterText(field('Nama target'), 'Liburan Jepang');
    await tester.enterText(field('Nominal target (Rp)'), '2000000');
    await tester.tap(find.widgetWithText(AppButton, 'Simpan perubahan'));
    await settleRoute(tester);

    expect(savingsApi.targetsOf('uid-1').single.name, 'Liburan Jepang');
    expect(savingsApi.targetsOf('uid-1').single.targetAmount, 2000000);
    expect(find.text('Target: Liburan Jepang'), findsOneWidget);
    expect(find.textContaining('dari Rp2.000.000'), findsOneWidget);
    expect(find.text('Kurang Rp1.700.000 lagi'), findsOneWidget);
    expect(await store.readSavingsQueue('uid-1'), isEmpty);

    await popRoute(tester);
    expect(find.text('Liburan Jepang'), findsOneWidget);
    expect(find.textContaining('15%'), findsOneWidget);
  });

  testWidgets('Offline: ubah target server meminta koneksi internet',
      (tester) async {
    txApi.seed('uid-1', [income(1000000)]);
    savingsApi.seedTarget('uid-1', target('t-1', 'Liburan', 1000000));
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    await openTab(tester, 'Nabung');
    await tester.tap(find.text('Liburan').first);
    await settleRoute(tester);
    await tester.tap(find.text('Ubah target'));
    await settleRoute(tester);

    goOffline();
    await settle(tester);
    expect(
      find.text('Ubah target memerlukan koneksi internet.'),
      findsOneWidget,
    );

    await tester.enterText(field('Nama target'), 'Liburan Jepang');
    await tester.enterText(field('Nominal target (Rp)'), '2000000');
    await tester.tap(find.widgetWithText(AppButton, 'Simpan perubahan'));
    await settle(tester);

    expect(
      find.text('Ubah target memerlukan koneksi internet.'),
      findsOneWidget,
    );
    expect(savingsApi.targetsOf('uid-1').single.name, 'Liburan');
    expect(savingsApi.targetsOf('uid-1').single.targetAmount, 1000000);
    expect(await store.readSavingsQueue('uid-1'), isEmpty);
    expect(savingsApi.calls.where((c) => c.startsWith('PATCH')), isEmpty);
  });

  testWidgets('Target di antrean tetap diubah lewat antrean (tanpa PATCH)',
      (tester) async {
    txApi.seed('uid-1', [income(1000000)]);
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);
    await openTab(tester, 'Nabung');

    goOffline();
    await settle(tester);
    await createTargetViaUi(tester, 'Laptop', '2000000');

    await tester.tap(find.text('Laptop').first);
    await settleRoute(tester);
    await tester.tap(find.text('Ubah target'));
    await settleRoute(tester);
    await tester.enterText(field('Nama target'), 'Laptop Baru');
    await tester.enterText(field('Nominal target (Rp)'), '3000000');
    await tester.tap(find.widgetWithText(AppButton, 'Simpan perubahan'));
    await settleRoute(tester);

    expect(find.text('Target: Laptop Baru'), findsOneWidget);
    expect(find.textContaining('dari Rp3.000.000'), findsOneWidget);
    final queue = await store.readSavingsQueue('uid-1');
    expect(queue, hasLength(1));
    expect(queue.single.name, 'Laptop Baru');
    expect(queue.single.targetAmount, 3000000);
    expect(savingsApi.calls.where((c) => c.startsWith('PATCH')), isEmpty);

    goOnline();
    await settle(tester);
    expect(await store.readSavingsQueue('uid-1'), isEmpty);
    expect(savingsApi.targetsOf('uid-1').single.name, 'Laptop Baru');
    expect(savingsApi.targetsOf('uid-1').single.targetAmount, 3000000);
  });

  testWidgets('Offline: hapus setoran/target server tampil pesan khusus; '
      'hapus item antrean tetap bisa', (tester) async {
    txApi.seed('uid-1', [income(500000)]);
    savingsApi.seedTarget('uid-1', target('t-1', 'Liburan', 1000000));
    savingsApi.seedEntry(
      'uid-1',
      entry('e-1', 't-1', SavingsEntryType.deposit, 100000, note: 'Gajian'),
    );
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    await openTab(tester, 'Nabung');
    await tester.tap(find.text('Liburan').first);
    await settleRoute(tester);

    goOffline();
    await settle(tester);

    // Hapus entri server: snackbar pesan offline mutation, server & antrean utuh.
    await tester.tap(find.text('Gajian'));
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Hapus'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Hapus'));
    await settle(tester);
    expect(find.text(kOfflineSavingsMutationMessage), findsOneWidget);
    expect(find.text('Tidak ada koneksi. Perubahan disimpan di antrean.'),
        findsNothing);
    expect(savingsApi.entriesOf('uid-1', 't-1'), hasLength(1));
    expect(await store.readSavingsQueue('uid-1'), isEmpty);
    ScaffoldMessenger.of(
      tester.element(find.byType(SavingsTargetDetailScreen)),
    ).clearSnackBars();
    await settle(tester);

    // Hapus target server: pesan sama, target tidak terhapus.
    await tester.tap(find.byTooltip('Hapus target'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Hapus'));
    await settle(tester);
    expect(find.text(kOfflineSavingsMutationMessage), findsOneWidget);
    expect(savingsApi.targetsOf('uid-1'), hasLength(1));
    expect(await store.readSavingsQueue('uid-1'), isEmpty);
    ScaffoldMessenger.of(
      tester.element(find.byType(SavingsTargetDetailScreen)),
    ).clearSnackBars();
    await settle(tester);

    // Item yang masih di antrean tetap bisa dihapus saat offline.
    await popRoute(tester);
    await createTargetViaUi(tester, 'Laptop', '2000000');
    await tester.tap(find.text('Laptop').first);
    await settleRoute(tester);
    await createEntryViaUi(
      tester,
      label: 'Setor',
      amount: '50000',
      note: 'DP',
    );
    await tester.tap(find.text('DP'));
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Hapus'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Hapus'));
    await settle(tester);
    expect(find.text('Entri berhasil dihapus'), findsOneWidget);
    expect(
      (await store.readSavingsQueue('uid-1'))
          .where((e) => e.operation == SavingsOperation.createEntry),
      isEmpty,
    );

    await popRoute(tester);
    await tester.tap(find.text('Laptop').first);
    await settleRoute(tester);
    await tester.tap(find.byTooltip('Hapus target'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Hapus'));
    await settleRoute(tester);
    expect(find.text('Liburan'), findsWidgets);
    expect(find.text('Laptop'), findsNothing);
    expect(
      (await store.readSavingsQueue('uid-1'))
          .where((e) => e.operation == SavingsOperation.createTarget),
      isEmpty,
    );
  });
}
