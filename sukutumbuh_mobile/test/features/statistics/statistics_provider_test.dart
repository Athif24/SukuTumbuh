import 'dart:async';
import 'dart:convert';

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

  Future<void> settle() async {
    for (var i = 0; i < 100; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  List<String> get statsMonths => api.calls
      .where((c) => c.startsWith('GET /transactions/statistics'))
      .map((c) => c.split('month=').last.split('&').first)
      .toList();

  void clearStatsCalls() => api.calls.removeWhere(
        (c) => c.startsWith('GET /transactions/statistics'),
      );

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

TransactionStatistics statsFor(
  String month,
  String today,
  int expense, {
  bool noTransactions = false,
}) =>
    TransactionStatistics(
      month: month,
      today: today,
      firstTransactionDate: noTransactions ? null : today,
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

  test('offline memakai cache per bulan; bulan sebelum firstDate -> Rp0 tanpa request',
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

    final callsBefore = h.api.calls.length;
    await h.controller.previousMonth();
    await h.flush();
    expect(h.state.selectedMonth, shiftMonth(month, -1));
    expect(h.state.offlineUnavailable, false);
    expect(h.state.data!.selectedTotalExpense, 0);
    expect(h.api.calls.length, callsBefore);
  });

  test('bulan tanpa cache dan firstTransactionDate belum diketahui -> Belum tersedia offline',
      () async {
    await h.auth.signInAs('uid-A');
    h.api.statisticsNextResponse = statsFor(month, today, 7000, noTransactions: true);
    await h.controller.load();
    await h.flush();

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
      previousDate: today,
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
    await mutations.delete('server-1', previousDate: today);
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

  group('muat statistik 12 bulan untuk offline', () {
    Future<void> clearCache12() async {
      final current = monthOfDate(DateFormatter.todayYmd());
      for (var i = 0; i < 12; i++) {
        await h.store.deleteCache('uid-A', statisticsCacheKey(shiftMonth(current, -i)));
      }
    }

    test('prefetch mengambil bulan berjalan lebih dulu, hanya sejak firstTransactionDate',
        () async {
      await h.auth.signInAs('uid-A');
      h.api.seed('uid-A', [
        TransactionItem(
          id: 'old',
          type: TransactionType.expense,
          amount: 1000,
          description: 'Tua',
          date: '${shiftMonth(month, -2)}-01',
          createdAt: DateTime(2026, 10, 1),
        ),
      ]);
      await h.settle();
      await clearCache12();
      h.clearStatsCalls();

      h.controller.ensureBackgroundPrefetch();
      await h.settle();

      expect(h.statsMonths, [
        month,
        shiftMonth(month, -1),
        shiftMonth(month, -2),
      ]);
      expect(h.state.isLoading, false);
    });

    test('firstTransactionDate null dan antrean kosong -> berhenti setelah bulan berjalan',
        () async {
      await h.auth.signInAs('uid-A');
      await h.settle();
      await clearCache12();
      h.clearStatsCalls();

      h.controller.ensureBackgroundPrefetch();
      await h.settle();

      expect(h.statsMonths, [month]);
      expect(
        await h.store.readCache('uid-A', statisticsCacheKey(shiftMonth(month, -1))),
        isNull,
      );
    });

    test('single-flight, berhenti saat jaringan gagal, lanjut di kesempatan berikutnya',
        () async {
      await h.auth.signInAs('uid-A');
      h.api.seed('uid-A', [
        TransactionItem(
          id: 'old',
          type: TransactionType.expense,
          amount: 1000,
          description: 'Tua',
          date: '${shiftMonth(month, -3)}-01',
          createdAt: DateTime(2026, 9, 1),
        ),
      ]);
      await h.settle();
      await clearCache12();
      h.clearStatsCalls();
      h.api.statisticsErrorCodeFor = (m) =>
          m == shiftMonth(month, -2) ? 'offline' : null;

      h.controller.ensureBackgroundPrefetch();
      h.controller.ensureBackgroundPrefetch();
      await h.controller.load();
      await h.settle();

      expect(h.statsMonths, [
        month,
        shiftMonth(month, -1),
        shiftMonth(month, -2),
      ]);
      expect(h.container.read(offlineStatusProvider).isOffline, true);

      h.api.statisticsErrorCodeFor = null;
      h.container.read(offlineStatusProvider.notifier).reportOnline();
      h.clearStatsCalls();
      h.controller.ensureBackgroundPrefetch();
      await h.settle();

      expect(h.statsMonths, [
        shiftMonth(month, -2),
        shiftMonth(month, -3),
      ]);
      expect(
        await h.store.readCache('uid-A', statisticsCacheKey(shiftMonth(month, -3))),
        isNotNull,
      );
    });

    test('ganti akun di tengah prefetch tidak menulis cache akun lama', () async {
      await h.auth.signInAs('uid-A');
      h.api.seed('uid-A', [
        TransactionItem(
          id: 'old',
          type: TransactionType.expense,
          amount: 1000,
          description: 'Tua',
          date: '${shiftMonth(month, -2)}-01',
          createdAt: DateTime(2026, 10, 1),
        ),
      ]);
      await h.settle();
      await clearCache12();
      final gate = Completer<void>();
      h.api.nextStatisticsGate = gate;
      h.controller.ensureBackgroundPrefetch();
      await h.flush();
      expect(h.api.nextStatisticsGate, isNull);

      await h.auth.signInAs('uid-B');
      gate.complete();
      await h.settle();

      expect(
        await h.store.readCache('uid-A', statisticsCacheKey(month)),
        isNull,
      );
      expect(
        await h.store.readCache('uid-B', statisticsCacheKey(month)),
        isNotNull,
      );
    });

    test('perubahan terkonfirmasi server: hapus cache lampau terdampak (termasuk >12 bulan) sebelum muat ulang, bulan berjalan tetap',
        () async {
      await h.auth.signInAs('uid-A');
      await h.settle();
      await clearCache12();
      const oldMonth = '2025-09';
      const untouched = '2025-08';
      final stale = jsonEncode(statsFor(oldMonth, today, 12345).toJson());
      await h.store.saveCache('uid-A', statisticsCacheKey(oldMonth), stale);
      await h.store.saveCache('uid-A', statisticsCacheKey(untouched), stale);
      final currentCache = jsonEncode(statsFor(month, today, 777).toJson());
      await h.store.saveCache('uid-A', statisticsCacheKey(month), currentCache);
      expect(
        await h.store.readCache('uid-A', statisticsCacheKey(month)),
        currentCache,
      );

      final gate = Completer<void>();
      h.api.statisticsGate = gate;
      final refreshFuture = h.controller.refreshAfterSync(
        affectedMonths: monthsAffectedByTransaction('2025-09-10'),
      );
      await h.flush();

      // Cache lampau terdampak sudah dibuang sebelum request selesai.
      expect(await h.store.readCache('uid-A', statisticsCacheKey(oldMonth)), isNull);
      expect(await h.store.readCache('uid-A', statisticsCacheKey('2025-10')), isNull);
      expect(await h.store.readCache('uid-A', statisticsCacheKey('2025-11')), isNull);
      // Cache yang tersisa tidak dihapus, tetapi firstTransactionDate-nya
      // dimundurkan ke awal bulan terdampak paling awal & divisor dihitung ulang.
      Future<TransactionStatistics> parse(String m) async =>
          TransactionStatistics.fromJson(
            jsonDecode((await h.store.readCache('uid-A', statisticsCacheKey(m)))!)
                as Map<String, dynamic>,
          );
      expect(await h.store.readCache('uid-A', statisticsCacheKey(untouched)), stale);
      expect((await parse(month)).selected.totalExpense, 777);
      expect((await parse(month)).firstTransactionDate, '2025-09-01');
      expect((await parse(month)).threeMonths.divisor, 3);

      gate.complete();
      await refreshFuture;
      await h.settle();

      expect(await h.store.readCache('uid-A', statisticsCacheKey(oldMonth)), isNotNull);
      expect(await h.store.readCache('uid-A', statisticsCacheKey('2025-10')), isNotNull);
      expect(await h.store.readCache('uid-A', statisticsCacheKey('2025-11')), isNotNull);
    });

    test('item serverConfirmed ikut membuang cache lampau terdampak saat sinkronisasi',
        () async {
      await h.auth.signInAs('uid-A');
      await h.settle();
      await clearCache12();
      const oldMonth = '2025-09';
      final stale = jsonEncode(statsFor(oldMonth, today, 12345).toJson());
      await h.store.saveCache('uid-A', statisticsCacheKey(oldMonth), stale);
      h.store.seedQueued(
        queued('confirmed', uid: 'uid-A', date: '2025-09-10', serverConfirmed: true),
      );

      await h.container.read(offlineSyncControllerProvider.notifier).sync();
      await h.settle();

      expect(await h.store.readCache('uid-A', statisticsCacheKey(oldMonth)), isNotNull);
      final parsed = TransactionStatistics.fromJson(
        jsonDecode(
          (await h.store.readCache('uid-A', statisticsCacheKey(oldMonth)))!,
        ) as Map<String, dynamic>,
      );
      expect(parsed.selected.totalExpense, 0);
    });

    test('update/delete online menerima tanggal lama dan menyegarkan bulan lama + baru',
        () async {
      await h.auth.signInAs('uid-A');
      await h.settle();
      await clearCache12();
      final oldMonth = shiftMonth(month, -4);
      final oldDate = '$oldMonth-10';
      h.api.seed('uid-A', [
        TransactionItem(
          id: 's-old',
          type: TransactionType.expense,
          amount: 5000,
          description: 'Lama',
          date: oldDate,
          createdAt: DateTime.parse('$oldDate' 'T08:00:00'),
        ),
      ]);
      final mutations =
          h.container.read(transactionMutationControllerProvider.notifier);
      h.clearStatsCalls();

      await mutations.update(
        id: 's-old',
        type: TransactionType.expense,
        amount: 5000,
        description: 'Dipindah',
        date: today,
        previousDate: oldDate,
      );
      await h.settle();

      expect(
        h.statsMonths,
        containsAll([shiftMonth(month, -4), shiftMonth(month, -3), shiftMonth(month, -2), month]),
      );
      expect(h.statsMonths.contains(shiftMonth(month, 1)), false);
      final aug = TransactionStatistics.fromJson(
        jsonDecode(
          (await h.store.readCache('uid-A', statisticsCacheKey(oldMonth)))!,
        ) as Map<String, dynamic>,
      );
      expect(aug.selected.totalExpense, 0);

      h.api.seed('uid-A', [
        TransactionItem(
          id: 's-del',
          type: TransactionType.expense,
          amount: 5000,
          description: 'Hapus',
          date: oldDate,
          createdAt: DateTime.parse('$oldDate' 'T08:00:00'),
        ),
      ]);
      h.clearStatsCalls();
      await mutations.delete('s-del', previousDate: oldDate);
      await h.settle();

      expect(
        h.statsMonths,
        containsAll([shiftMonth(month, -4), shiftMonth(month, -3), shiftMonth(month, -2), month]),
      );
    });

    test('propagasi firstTransactionDate menerima null saat semua transaksi dihapus',
        () async {
      await h.auth.signInAs('uid-A');
      h.api.seed('uid-A', [
        TransactionItem(
          id: 's1',
          type: TransactionType.expense,
          amount: 5000,
          description: 'Awal',
          date: '2026-10-01',
          createdAt: DateTime(2026, 10, 1, 8),
        ),
      ]);
      await h.controller.load();
      await h.controller.previousMonth();
      await h.settle();

      Future<TransactionStatistics> readCached(String m) async =>
          TransactionStatistics.fromJson(
            jsonDecode((await h.store.readCache('uid-A', statisticsCacheKey(m)))!)
                as Map<String, dynamic>,
          );
      expect((await readCached(month)).threeMonths.divisor, 3);
      expect((await readCached(shiftMonth(month, -1))).firstTransactionDate, '2026-10-01');

      h.api.seed('uid-A', const []);
      await h.controller.refreshAfterSync();
      await h.settle();

      expect((await readCached(month)).firstTransactionDate, isNull);
      expect((await readCached(month)).threeMonths.divisor, 1);
      expect((await readCached(shiftMonth(month, -1))).firstTransactionDate, isNull);
      expect((await readCached(shiftMonth(month, -1))).threeMonths.divisor, 1);
    });

    test('prefetch hanya dipicu setelah sinkronisasi selesai, termasuk jalur antrean kosong',
        () async {
      await h.auth.signInAs('uid-A');
      await h.settle();
      await clearCache12();
      h.clearStatsCalls();
      h.store.seedQueued(queued('q1', uid: 'uid-A', date: today));
      h.api.createGate = Completer<void>();

      final syncFuture =
          h.container.read(offlineSyncControllerProvider.notifier).sync();
      await h.flush();
      expect(
        h.container.read(offlineSyncControllerProvider.notifier).isSyncing,
        true,
      );
      expect(h.statsMonths, isEmpty);

      h.api.createGate!.complete();
      await syncFuture;
      await h.settle();
      expect(h.statsMonths, isNotEmpty);

      await clearCache12();
      h.clearStatsCalls();
      await h.container.read(offlineSyncControllerProvider.notifier).sync();
      await h.settle();
      expect(h.statsMonths, isNotEmpty);
    });

    test('load() online tetap meminta ke server walau firstTransactionDate sudah diketahui',
        () async {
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
      await h.controller.load();
      await h.settle();
      h.clearStatsCalls();

      await h.controller.setMonth(shiftMonth(month, -1));
      await h.flush();

      expect(h.statsMonths.contains(shiftMonth(month, -1)), true);
      expect(h.state.offlineUnavailable, false);
      expect(h.state.data!.selectedTotalExpense, 0);
    });

    test('recomputeFromQueue() online tidak memasang Rp0', () async {
      await h.auth.signInAs('uid-A');
      h.api.statisticsNextResponse = statsFor(month, today, 5000);
      await h.controller.load();
      await h.settle();
      h.api.statisticsErrorCodeFor = (_) => '500';
      await h.controller.setMonth(shiftMonth(month, -1));
      await h.flush();
      expect(h.state.data, isNull);

      h.api.statisticsErrorCodeFor = null;
      h.clearStatsCalls();
      await h.controller.recomputeFromQueue();
      expect(h.state.data, isNull);

      await h.controller.load(force: true);
      await h.flush();
      expect(h.statsMonths.contains(shiftMonth(month, -1)), true);
    });

    test('jalan pintas Rp0 butuh cache server; antrean saja tidak cukup, tetapi boleh memundurkan tanggal pertama',
        () async {
      await h.auth.signInAs('uid-A');
      await h.settle();
      await clearCache12();
      h.connectivity.setConnected(false);
      await h.flush();
      h.store.seedQueued(
        queued('q-old', uid: 'uid-A', date: '${shiftMonth(month, -2)}-01'),
      );

      await h.controller.setMonth(shiftMonth(month, -3));
      await h.flush();
      expect(h.state.offlineUnavailable, true);
      expect(h.state.data, isNull);

      await h.store.saveCache(
        'uid-A',
        statisticsCacheKey(month),
        jsonEncode(statsFor(month, today, 1000).toJson()),
      );
      await h.controller.load(force: true);
      await h.flush();
      expect(h.state.offlineUnavailable, false);
      expect(h.state.data!.selectedTotalExpense, 0);
    });

    test('bulan terdampak lebih awal dari firstDate cache memundurkan cache tersisa sebelum request',
        () async {
      await h.auth.signInAs('uid-A');
      final prevMonth = shiftMonth(month, -1);
      final oldMonth = shiftMonth(month, -4);
      final initialDate = '$prevMonth-15';
      final oldDate = '$oldMonth-10';
      final oldMonthStart = monthStart(oldMonth);
      h.api.seed('uid-A', [
        TransactionItem(
          id: 's1',
          type: TransactionType.expense,
          amount: 5000,
          description: 'Awal',
          date: initialDate,
          createdAt: DateTime.parse('$initialDate' 'T08:00:00'),
        ),
      ]);
      await h.controller.load();
      await h.controller.previousMonth();
      await h.settle();

      Future<TransactionStatistics> readCached(String m) async =>
          TransactionStatistics.fromJson(
            jsonDecode((await h.store.readCache('uid-A', statisticsCacheKey(m)))!)
                as Map<String, dynamic>,
          );
      expect((await readCached(month)).firstTransactionDate, initialDate);
      expect((await readCached(month)).threeMonths.divisor, 2);

      final gate = Completer<void>();
      h.api.statisticsGate = gate;
      final future = h.controller.refreshAfterSync(
        affectedMonths: monthsAffectedByTransaction(oldDate),
      );
      await h.flush();

      // Sebelum request selesai, cache tersisa sudah dimundurkan.
      expect((await readCached(month)).firstTransactionDate, oldMonthStart);
      expect((await readCached(month)).threeMonths.divisor, 3);
      expect((await readCached(month)).threeMonths.totalExpense, 5000);
      expect((await readCached(prevMonth)).firstTransactionDate, oldMonthStart);
      expect((await readCached(prevMonth)).threeMonths.divisor, 3);

      h.api.seed('uid-A', [
        TransactionItem(
          id: 's1',
          type: TransactionType.expense,
          amount: 5000,
          description: 'Awal',
          date: initialDate,
          createdAt: DateTime.parse('$initialDate' 'T08:00:00'),
        ),
        TransactionItem(
          id: 's2',
          type: TransactionType.expense,
          amount: 4000,
          description: 'Mundur',
          date: oldDate,
          createdAt: DateTime.parse('$oldDate' 'T08:00:00'),
        ),
      ]);
      gate.complete();
      await future;
      await h.settle();
      expect((await readCached(month)).firstTransactionDate, oldDate);
      expect((await readCached(month)).threeMonths.divisor, 3);
    });

    test('bila request gagal, firstTransactionDate cache tersisa tetap dimundurkan',
        () async {
      await h.auth.signInAs('uid-A');
      h.api.seed('uid-A', [
        TransactionItem(
          id: 's1',
          type: TransactionType.expense,
          amount: 5000,
          description: 'Awal',
          date: '2026-11-15',
          createdAt: DateTime(2026, 11, 15, 8),
        ),
      ]);
      await h.controller.load();
      await h.settle();
      h.api.statisticsErrorCodeFor = (_) => 'offline';

      await h.controller.refreshAfterSync(
        affectedMonths: monthsAffectedByTransaction('2026-08-10'),
      );
      await h.settle();

      final cached = TransactionStatistics.fromJson(
        jsonDecode((await h.store.readCache('uid-A', statisticsCacheKey(month)))!)
            as Map<String, dynamic>,
      );
      expect(cached.firstTransactionDate, '2026-08-01');
      expect(cached.threeMonths.divisor, 3);
    });

    test('PATCH replay memasukkan serverItem.date ke affectedMonths', () async {
      await h.auth.signInAs('uid-A');
      await h.settle();
      await clearCache12();
      await h.store.saveCache(
        'uid-A',
        statisticsCacheKey('2026-08'),
        jsonEncode(statsFor('2026-08', today, 9999).toJson()),
      );
      h.api.seedWithId(
        'uid-A',
        TransactionItem(
          id: 'rep',
          type: TransactionType.expense,
          amount: 5000,
          description: 'Server lama',
          date: '2026-08-10',
          createdAt: DateTime(2026, 8, 10, 8),
        ),
      );
      h.store.seedQueued(queued('rep', uid: 'uid-A', date: today, amount: 7000));

      await h.container.read(offlineSyncControllerProvider.notifier).sync();
      await h.settle();

      expect(h.api.calls.contains('PATCH /transactions/rep'), true);
      final aug = TransactionStatistics.fromJson(
        jsonDecode(
          (await h.store.readCache('uid-A', statisticsCacheKey('2026-08')))!,
        ) as Map<String, dynamic>,
      );
      expect(aug.selected.totalExpense, 0);
    });
  });
}
