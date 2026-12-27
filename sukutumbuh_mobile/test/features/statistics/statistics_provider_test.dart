import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/core/offline/offline_providers.dart';
import 'package:sukutumbuh_mobile/core/utils/date_formatter.dart';
import 'package:sukutumbuh_mobile/features/auth/data/auth_gateway.dart';
import 'package:sukutumbuh_mobile/features/auth/providers/auth_providers.dart';
import 'package:sukutumbuh_mobile/features/statistics/models/transaction_statistics.dart';
import 'package:sukutumbuh_mobile/features/statistics/providers/statistics_providers.dart';
import 'package:sukutumbuh_mobile/features/statistics/utils/statistics_calculator.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/queued_transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/providers/offline_sync_controller.dart';
import 'package:sukutumbuh_mobile/features/transactions/providers/transactions_providers.dart';

import '../../fakes.dart';

class _Harness {
  _Harness({bool connected = true}) {
    auth = FakeAuthGateway();
    api = FakeTransactionsApi(auth);
    store = FakeOfflineStore();
    connectivity = FakeConnectivityGateway(connected: connected);
    container = ProviderContainer(
      overrides: [
        authGatewayProvider.overrideWithValue(auth),
        transactionsApiProvider.overrideWithValue(api),
        offlineStoreProvider.overrideWithValue(store),
        connectivityGatewayProvider.overrideWithValue(connectivity),
      ],
    );
    container.read(offlineSyncControllerProvider.notifier);
    authSub = container.listen(authStateChangesProvider, (_, _) {});
  }

  late final ProviderSubscription<AsyncValue<AppAuthUser?>> authSub;

  late final FakeAuthGateway auth;
  late final FakeTransactionsApi api;
  late final FakeOfflineStore store;
  late final FakeConnectivityGateway connectivity;
  late final ProviderContainer container;

  StatisticsController get controller =>
      container.read(statisticsControllerProvider.notifier);

  StatisticsState get state => container.read(statisticsControllerProvider);

  Future<void> flush() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> dispose() async {
    authSub.close();
    connectivity.dispose();
    container.dispose();
    auth.dispose();
    await Future<void>.delayed(Duration.zero);
  }
}

QueuedTransaction queued(
  String id, {
  required String uid,
  required String date,
  int amount = 10000,
  TransactionType type = TransactionType.expense,
  QueueStatus status = QueueStatus.pending,
  bool serverConfirmed = false,
}) {
  final now = DateTime(2026, 12, 27, 10);
  return QueuedTransaction(
    id: id,
    accountUid: uid,
    type: type,
    amount: amount,
    description: 'Antrean $id',
    date: date,
    status: status,
    attempted: false,
    revision: 1,
    createdAt: now,
    updatedAt: now,
    serverConfirmed: serverConfirmed,
  );
}

TransactionStatistics statsFor(String month, String today, int expense) =>
    TransactionStatistics(
      month: month,
      today: today,
      firstTransactionDate: today,
      selected: StatisticsSelected(
        from: monthStart(month),
        to: today,
        totalIncome: 0,
        totalExpense: expense,
      ),
      weekDivisor: weekDivisorForMonth(month, today),
      threeMonths: StatisticsThreeMonths(
        from: monthStart(shiftMonth(month, -2)),
        to: today,
        totalIncome: 0,
        totalExpense: expense,
        divisor: 1,
      ),
      topExpenses: const [],
    );

void main() {
  late _Harness h;
  final today = DateFormatter.todayYmd();
  final month = monthOfDate(today);

  setUp(() => h = _Harness());

  tearDown(() => h.dispose());

  test('overlay antrean mengikuti aturan effectiveSummary', () async {
    await h.auth.signInAs('uid-A');
    h.api.seed('uid-A', [
      TransactionItem(
        id: 's1',
        type: TransactionType.expense,
        amount: 5000,
        description: 'Kopi',
        date: today,
        createdAt: DateTime(2026, 12, 26, 8),
      ),
    ]);
    h.store.seedQueued(queued('q-pending', uid: 'uid-A', date: today, amount: 2000));
    h.store.seedQueued(queued('q-sending', uid: 'uid-A', date: today,
        amount: 3000, status: QueueStatus.sending));
    h.store.seedQueued(queued('q-confirmed', uid: 'uid-A', date: today,
        amount: 9999, serverConfirmed: true));
    h.store.seedQueued(queued('q-failed', uid: 'uid-A', date: today,
        amount: 8888, status: QueueStatus.failed));
    h.store.seedQueued(queued('q-delete', uid: 'uid-A', date: today,
        amount: 7777, status: QueueStatus.pendingDelete));
    final tomorrow = DateFormatter.toYmd(
      DateFormatter.parseYmd(today)!.add(const Duration(days: 1)),
    );
    h.store.seedQueued(queued('q-future', uid: 'uid-A', date: tomorrow,
        amount: 6666));

    await h.controller.load();
    await h.flush();

    expect(h.state.hasLoaded, true);
    expect(h.state.data!.selectedTotalExpense, 10000);
    expect(h.state.data!.topExpenses.map((e) => e.id).contains('q-pending'), true);
    expect(h.state.data!.topExpenses.map((e) => e.id).contains('q-confirmed'), false);
    expect(h.state.data!.topExpenses.map((e) => e.id).contains('q-future'), false);
  });

  test('offline memakai cache per bulan; bulan tanpa cache -> Belum tersedia offline',
      () async {
    await h.auth.signInAs('uid-A');
    h.api.seed('uid-A', [
      TransactionItem(
        id: 's1',
        type: TransactionType.expense,
        amount: 7000,
        description: 'Makan',
        date: today,
        createdAt: DateTime(2026, 12, 26, 8),
      ),
    ]);
    await h.controller.load();
    await h.flush();
    expect(h.state.data!.selectedTotalExpense, 7000);
    expect(await h.store.readCache('uid-A', statisticsCacheKey(month)), isNotNull);

    h.connectivity.setConnected(false);
    await h.controller.load(force: true);
    await h.flush();
    expect(h.state.offlineUnavailable, false);
    expect(h.state.data!.selectedTotalExpense, 7000);

    await h.controller.previousMonth();
    await h.flush();
    expect(h.state.selectedMonth, shiftMonth(month, -1));
    expect(h.state.offlineUnavailable, true);
    expect(h.state.data, isNull);
  });

  test('ganti bulan membatas next di bulan berjalan', () async {
    await h.auth.signInAs('uid-A');
    await h.controller.load();
    await h.flush();
    expect(h.state.selectedMonth, month);

    await h.controller.nextMonth();
    await h.flush();
    expect(h.state.selectedMonth, month);
    expect(
      h.api.calls.where((c) => c.startsWith('GET /transactions/statistics')),
      hasLength(1),
    );

    await h.controller.previousMonth();
    await h.flush();
    expect(h.state.selectedMonth, shiftMonth(month, -1));
    expect(h.state.data!.selectedTo, monthEnd(shiftMonth(month, -1)));
  });

  test('isolasi cache dan antrean per akun', () async {
    await h.auth.signInAs('uid-A');
    h.api.seed('uid-A', [
      TransactionItem(
        id: 'a1',
        type: TransactionType.expense,
        amount: 4000,
        description: 'A',
        date: today,
        createdAt: DateTime(2026, 12, 26, 8),
      ),
    ]);
    h.store.seedQueued(queued('qa', uid: 'uid-A', date: today, amount: 1000));
    await h.controller.load();
    await h.flush();
    // Layar Statistik men-watch state -> listener perubahan akun aktif.
    expect(h.state.data!.selectedTotalExpense, 5000);
    expect(await h.store.readCache('uid-B', statisticsCacheKey(month)), isNull);

    h.api.seed('uid-B', [
      TransactionItem(
        id: 'b1',
        type: TransactionType.expense,
        amount: 9000,
        description: 'B',
        date: today,
        createdAt: DateTime(2026, 12, 26, 8),
      ),
    ]);
    await h.auth.signInAs('uid-B');
    await h.flush();
    expect(h.state.data!.selectedTotalExpense, 9000);
    expect(await h.store.readCache('uid-B', statisticsCacheKey(month)), isNotNull);
  });

  test('respons lama tidak menimpa bulan yang baru dipilih', () async {
    await h.auth.signInAs('uid-A');
    final gate = Completer<void>();
    h.api.statisticsGate = gate;
    h.api.seed('uid-A', [
      TransactionItem(
        id: 's1',
        type: TransactionType.expense,
        amount: 3000,
        description: 'Des',
        date: today,
        createdAt: DateTime(2026, 12, 26, 8),
      ),
    ]);
    final loadFuture = h.controller.load();
    await Future<void>.delayed(Duration.zero);
    final monthFuture = h.controller.setMonth(shiftMonth(month, -1));
    gate.complete();
    await Future.wait([loadFuture, monthFuture]);
    await h.flush();

    expect(h.state.selectedMonth, shiftMonth(month, -1));
    expect(h.state.data!.month, shiftMonth(month, -1));
    expect(h.state.data!.selectedTotalExpense, 0);
  });

  test('sinkronisasi sukses tanpa membuka Statistik lalu offline: transaksi terhitung tepat satu kali',
      () async {
    h.connectivity.setConnected(false);
    await h.auth.signInAs('uid-A');
    // Layar Statistik TIDAK dibuka / statisticsController tidak di-read.
    await h.container.read(transactionMutationControllerProvider.notifier).create(
          type: TransactionType.expense,
          amount: 12500,
          description: 'Roti',
          date: today,
        );
    await h.flush();
    expect(await h.store.readQueue('uid-A'), hasLength(1));
    expect(
      await h.store.readCache('uid-A', statisticsCacheKey(month)),
      isNull,
    );

    h.connectivity.setConnected(true);
    await h.container.read(offlineSyncControllerProvider.notifier).sync();
    await h.flush();

    // Cache bulan berjalan tersimpan walau layar Statistik belum pernah dibuka.
    final cached = await h.store.readCache('uid-A', statisticsCacheKey(month));
    expect(cached, isNotNull);
    expect(await h.store.readQueue('uid-A'), isEmpty);
    final statsCalls = h.api.calls
        .where((c) => c.startsWith('GET /transactions/statistics?month=$month'))
        .toList();
    expect(statsCalls, hasLength(1));

    h.connectivity.setConnected(false);
    await h.controller.load();
    await h.flush();
    expect(h.state.offlineUnavailable, false);
    expect(h.state.data!.selectedTotalExpense, 12500);
    expect(h.state.data!.topExpenses, hasLength(1));
    expect(h.state.data!.topExpenses.single.amount, 12500);
  });

  test('gagal memuat statistik tidak menggagalkan sinkronisasi', () async {
    h.connectivity.setConnected(false);
    await h.auth.signInAs('uid-A');
    await h.container.read(transactionMutationControllerProvider.notifier).create(
          type: TransactionType.expense,
          amount: 4000,
          description: 'Teh',
          date: today,
        );
    await h.flush();
    h.api.statisticsErrorCode = '500';
    h.connectivity.setConnected(true);

    await h.container.read(offlineSyncControllerProvider.notifier).sync();
    await h.flush();

    expect(await h.store.readQueue('uid-A'), isEmpty);
    expect(h.container.read(offlineStatusProvider).isOffline, false);
    expect(await h.store.readSnapshot('uid-A'), isNotNull);
    expect(await h.store.readCache('uid-A', statisticsCacheKey(month)), isNull);
  });

  test('ubah/hapus transaksi server online menyegarkan cache statistik', () async {
    await h.auth.signInAs('uid-A');
    h.api.seed('uid-A', [
      TransactionItem(
        id: 'server-1',
        type: TransactionType.expense,
        amount: 5000,
        description: 'Lama',
        date: today,
        createdAt: DateTime(2026, 12, 26, 8),
      ),
    ]);
    final mutations =
        h.container.read(transactionMutationControllerProvider.notifier);
    await mutations.update(
      id: 'server-1',
      type: TransactionType.expense,
      amount: 8000,
      description: 'Diubah',
      date: today,
    );
    await h.flush();
    expect(
      await h.store.readCache('uid-A', statisticsCacheKey(month)),
      isNotNull,
    );
    expect(
      h.api.calls.where((c) => c == 'GET /transactions/statistics?month=$month&today=$today'),
      hasLength(1),
    );
    await h.controller.load();
    await h.flush();
    expect(h.state.data!.selectedTotalExpense, 8000);

    h.api.calls.removeWhere((c) => c.startsWith('GET /transactions/statistics'));
    await mutations.delete('server-1');
    await h.flush();
    expect(
      h.api.calls.where((c) => c == 'GET /transactions/statistics?month=$month&today=$today'),
      hasLength(1),
    );
    await h.controller.load(force: true);
    await h.flush();
    expect(h.state.data!.selectedTotalExpense, 0);
  });

  test('pull-to-refresh tidak memicu dua request statistik untuk bulan sama',
      () async {
    await h.auth.signInAs('uid-A');
    await h.controller.load();
    await h.flush();
    h.api.calls.removeWhere(
      (c) => c.startsWith('GET /transactions/statistics'),
    );

    await h.controller.refreshFromUser();
    await h.flush();
    final statsCalls = h.api.calls
        .where((c) => c.startsWith('GET /transactions/statistics'))
        .toList();
    expect(statsCalls, hasLength(1));
  });

  test('ganti bulan mengosongkan data/base, tampil loading, dan cache hanya milik bulan itu',
      () async {
    await h.auth.signInAs('uid-A');
    h.api.seed('uid-A', [
      TransactionItem(
        id: 'des',
        type: TransactionType.expense,
        amount: 7000,
        description: 'Des',
        date: today,
        createdAt: DateTime(2026, 12, 26, 8),
      ),
      TransactionItem(
        id: 'nov',
        type: TransactionType.expense,
        amount: 3000,
        description: 'Nov',
        date: '${shiftMonth(month, -1)}-15',
        createdAt: DateTime(2026, 11, 15, 8),
      ),
    ]);
    await h.controller.load();
    await h.flush();
    expect(h.state.data!.selectedTotalExpense, 7000);
    expect(h.state.base!.month, month);

    final prevMonth = shiftMonth(month, -1);
    final rawCurrent = await h.store.readCache('uid-A', statisticsCacheKey(month));
    // Cache bulan baru sengaja berisi payload bulan lama.
    await h.store.saveCache(
      'uid-A',
      statisticsCacheKey(prevMonth),
      rawCurrent!.replaceFirst('"month":"$month"', '"month":"$prevMonth"'),
    );
    final gate = Completer<void>();
    h.api.statisticsGate = gate;
    final switchFuture = h.controller.previousMonth();
    expect(h.state.selectedMonth, prevMonth);
    expect(h.state.data, isNull);
    expect(h.state.base, isNull);
    expect(h.state.isLoading, true);
    expect(h.state.hasLoaded, false);
    gate.complete();
    await switchFuture;
    await h.flush();
    expect(h.state.data!.month, prevMonth);
    expect(h.state.data!.selectedTotalExpense, 3000);

    // Saat offline, cache yang bukan milik bulan terpilih tidak boleh tampil.
    final rawPrev = await h.store.readCache('uid-A', statisticsCacheKey(prevMonth));
    await h.store.saveCache(
      'uid-A',
      statisticsCacheKey(prevMonth),
      rawPrev!.replaceFirst('"month":"$prevMonth"', '"month":"$month"'),
    );
    h.connectivity.setConnected(false);
    await h.controller.load(force: true);
    await h.flush();
    expect(h.state.data, isNull);
    expect(h.state.offlineUnavailable, true);
  });

  test('transaksi dicatat saat request load berjalan ikut terhitung', () async {
    await h.auth.signInAs('uid-A');
    h.api.seed('uid-A', [
      TransactionItem(
        id: 's1',
        type: TransactionType.expense,
        amount: 5000,
        description: 'Awal',
        date: today,
        createdAt: DateTime(2026, 12, 26, 8),
      ),
    ]);
    final gate = Completer<void>();
    h.api.nextStatisticsGate = gate;
    final loadFuture = h.controller.load();
    await Future<void>.delayed(Duration.zero);
    // Tetap offline agar create tidak memicu sync yang mengosongkan antrean.
    h.connectivity.setConnected(false);
    await h.container.read(transactionMutationControllerProvider.notifier).create(
          type: TransactionType.expense,
          amount: 2500,
          description: 'Dicatat saat request',
          date: today,
        );
    await h.flush();
    expect(await h.store.readQueue('uid-A'), hasLength(1));

    gate.complete();
    await loadFuture;
    await h.flush();
    expect(h.state.data!.selectedTotalExpense, 7500);
    expect(h.state.queue, hasLength(1));
    expect(h.state.isLoading, false);
  });

  test('load lama tidak menimpa state/cache bila refreshAfterSync berhasil untuk bulan itu',
      () async {
    await h.auth.signInAs('uid-A');
    final gate = Completer<void>();
    h.api.nextStatisticsGate = gate;
    h.api.statisticsNextResponse = statsFor(month, today, 1000);
    final loadFuture = h.controller.load();
    await h.flush();
    expect(h.api.nextStatisticsGate, isNull); // gate sudah dipakai request lama

    h.api.seed('uid-A', [
      TransactionItem(
        id: 'new',
        type: TransactionType.expense,
        amount: 9000,
        description: 'Baru',
        date: today,
        createdAt: DateTime(2026, 12, 27, 8),
      ),
    ]);
    await h.controller.refreshAfterSync();
    await h.flush();
    expect(h.state.data!.selectedTotalExpense, 9000);
    final cachedAfterRefresh =
        await h.store.readCache('uid-A', statisticsCacheKey(month));

    gate.complete();
    await loadFuture;
    await h.flush();
    expect(h.state.data!.selectedTotalExpense, 9000);
    expect(
      await h.store.readCache('uid-A', statisticsCacheKey(month)),
      cachedAfterRefresh,
    );
    expect(h.state.isLoading, false);
  });

  test('bila refreshAfterSync gagal, load lama tetap dipakai dan loading tidak macet',
      () async {
    await h.auth.signInAs('uid-A');
    final gate = Completer<void>();
    h.api.nextStatisticsGate = gate;
    h.api.statisticsNextResponse = statsFor(month, today, 3000);
    h.api.statisticsErrorCode = '500';
    final loadFuture = h.controller.load();
    await h.flush();
    expect(h.api.nextStatisticsGate, isNull); // gate sudah dipakai request lama

    // refreshAfterSync gagal -> versi bulan tidak naik.
    await h.controller.refreshAfterSync();
    h.api.statisticsErrorCode = null;
    gate.complete();
    await loadFuture;
    await h.flush();

    expect(h.state.data!.selectedTotalExpense, 3000);
    expect(h.state.isLoading, false);
    h.api.calls.removeWhere(
      (c) => c.startsWith('GET /transactions/statistics'),
    );
    await h.controller.load(force: true);
    await h.flush();
    expect(
      h.api.calls.where((c) => c.startsWith('GET /transactions/statistics')),
      hasLength(1),
    );
    expect(h.state.data!.selectedTotalExpense, 0);
    expect(h.state.isLoading, false);
  });

  test('transaksi dicatat saat request refreshAfterSync berjalan ikut ter-overlay',
      () async {
    await h.auth.signInAs('uid-A');
    h.api.seed('uid-A', [
      TransactionItem(
        id: 'server',
        type: TransactionType.expense,
        amount: 4000,
        description: 'Server',
        date: today,
        createdAt: DateTime(2026, 12, 26, 8),
      ),
    ]);
    final gate = Completer<void>();
    h.api.nextStatisticsGate = gate;
    final refreshFuture = h.controller.refreshAfterSync();
    await h.flush();
    expect(h.api.nextStatisticsGate, isNull); // gate dipakai request refreshAfterSync

    // Tetap offline agar create tidak memicu sync yang mengosongkan antrean.
    h.connectivity.setConnected(false);
    await h.container.read(transactionMutationControllerProvider.notifier).create(
          type: TransactionType.expense,
          amount: 1500,
          description: 'Dicatat saat refresh',
          date: today,
        );
    await h.flush();
    expect(await h.store.readQueue('uid-A'), hasLength(1));

    gate.complete();
    await refreshFuture;
    await h.flush();
    expect(h.state.data!.selectedTotalExpense, 5500);
    expect(h.state.queue, hasLength(1));
    expect(h.state.isLoading, false);
  });
}
