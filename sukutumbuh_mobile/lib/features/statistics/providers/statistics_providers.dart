import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/offline/offline_providers.dart';
import '../../../core/offline/offline_store.dart';
import '../../../core/utils/date_formatter.dart';
import '../../auth/data/auth_gateway.dart';
import '../../auth/providers/auth_providers.dart';
import '../../transactions/models/queued_transaction.dart';
import '../../transactions/providers/offline_sync_controller.dart';
import '../../transactions/providers/transactions_providers.dart';
import '../models/transaction_statistics.dart';
import '../utils/statistics_calculator.dart';

const String kStatisticsCachePrefix = 'statistics:';

String statisticsCacheKey(String month) => '$kStatisticsCachePrefix$month';

class StatisticsCacheRevisionNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Revisi cache statistik (dinaikkan saat cache statistik disimpan).
final statisticsCacheRevisionProvider =
    NotifierProvider<StatisticsCacheRevisionNotifier, int>(
  StatisticsCacheRevisionNotifier.new,
);

enum StatisticsMode { perWeek, perMonth }

class StatisticsState {
  const StatisticsState({
    required this.selectedMonth,
    required this.mode,
    this.data,
    this.base,
    this.queue = const [],
    this.isLoading = false,
    this.error,
    this.hasLoaded = false,
    this.offlineUnavailable = false,
  });

  final String selectedMonth;
  final StatisticsMode mode;
  final StatisticsViewData? data;
  final TransactionStatistics? base;
  final List<QueuedTransaction> queue;
  final bool isLoading;
  final Object? error;
  final bool hasLoaded;
  final bool offlineUnavailable;

  StatisticsState copyWith({
    String? selectedMonth,
    StatisticsMode? mode,
    StatisticsViewData? data,
    bool clearData = false,
    TransactionStatistics? base,
    bool clearBase = false,
    List<QueuedTransaction>? queue,
    bool? isLoading,
    Object? error,
    bool clearError = false,
    bool? hasLoaded,
    bool? offlineUnavailable,
  }) {
    return StatisticsState(
      selectedMonth: selectedMonth ?? this.selectedMonth,
      mode: mode ?? this.mode,
      data: clearData ? null : (data ?? this.data),
      base: clearBase ? null : (base ?? this.base),
      queue: queue ?? this.queue,
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
      hasLoaded: hasLoaded ?? this.hasLoaded,
      offlineUnavailable: offlineUnavailable ?? this.offlineUnavailable,
    );
  }

  static StatisticsState initial() => StatisticsState(
        selectedMonth: monthOfDate(DateFormatter.todayYmd()),
        mode: StatisticsMode.perWeek,
      );
}

class StatisticsController extends Notifier<StatisticsState> {
  String? _loadedUid;
  String? _loadedMonth;
  String? _loadingUidMonth;
  bool _loading = false;
  int _generation = 0;
  final Map<String, int> _monthVersions = {};
  final Set<String> _inFlightMonths = {};
  bool _prefetchRunning = false;
  String? _prefetchUid;
  Object? _prefetchToken;
  bool _prefetchReschedule = false;
  TransactionStatistics? _base;
  ({DateTime at, String uid, Set<String> months})? _lastSyncRefresh;

  @override
  StatisticsState build() {
    ref.keepAlive();
    ref.onDispose(() {
      _prefetchToken = Object();
      _prefetchRunning = false;
      _prefetchReschedule = false;
    });
    final authSub = ref.listen<AsyncValue<AppAuthUser?>>(
      authStateChangesProvider,
      (previous, next) {
        final uid = next.value?.uid;
        if (previous?.value?.uid == uid && _loadedUid == uid) return;
        Future.microtask(() => _handleAuthChanged(uid));
      },
    );
    final queueSub = ref.listen<int>(
      queueRevisionProvider,
      (_, _) => Future.microtask(() => recomputeFromQueue()),
    );
    ref.onDispose(() {
      authSub.close();
      queueSub.close();
    });
    return StatisticsState.initial();
  }

  String? get _uid => ref.read(authGatewayProvider).currentUser?.uid;

  String _today() => DateFormatter.todayYmd();

  bool _isUid(String uid) => ref.mounted && _currentUid() == uid;

  bool _isCurrent(int generation, String uid, String month) {
    return ref.mounted &&
        generation == _generation &&
        ref.read(authGatewayProvider).currentUser?.uid == uid &&
        state.selectedMonth == month;
  }

  int _monthVersion(String month) => _monthVersions[month] ?? 0;

  void _bumpMonthVersion(String month) {
    _monthVersions[month] = _monthVersion(month) + 1;
  }

  bool _isCurrentLoad(int generation, String uid, String month, int version) {
    return _isCurrent(generation, uid, month) && _monthVersion(month) == version;
  }

  Future<void> _handleAuthChanged(String? uid) async {
    _generation++;
    _loading = false;
    _loadingUidMonth = null;
    _loadedUid = null;
    _loadedMonth = null;
    _base = null;
    _monthVersions.clear();
    _lastSyncRefresh = null;
    _prefetchToken = Object();
    _prefetchReschedule = false;
    state = StatisticsState.initial();
    if (uid == null || ref.read(registrationInProgressProvider)) return;
    await load(force: true);
  }

  void setMode(StatisticsMode mode) {
    if (state.mode == mode) return;
    state = state.copyWith(mode: mode);
  }

  Future<void> previousMonth() => setMonth(shiftMonth(state.selectedMonth, -1));

  Future<void> nextMonth() async {
    final current = monthOfDate(_today());
    final next = shiftMonth(state.selectedMonth, 1);
    if (next.compareTo(current) > 0) return;
    await setMonth(next);
  }

  Future<void> setMonth(String month) async {
    final current = monthOfDate(_today());
    final safeMonth = month.compareTo(current) > 0 ? current : month;
    if (safeMonth == state.selectedMonth && state.hasLoaded) {
      return;
    }
    _generation++;
    _loading = false;
    _loadingUidMonth = null;
    _loadedUid = null;
    _loadedMonth = null;
    _base = null;
    state = state.copyWith(
      selectedMonth: safeMonth,
      clearData: true,
      clearBase: true,
      isLoading: true,
      clearError: true,
      hasLoaded: false,
      offlineUnavailable: false,
    );
    await load(force: true);
  }

  Future<void> load({bool force = false}) async {
    final uid = _uid;
    final month = state.selectedMonth;
    if (uid == null) {
      _generation++;
      _loading = false;
      _loadingUidMonth = null;
      _loadedUid = null;
      _loadedMonth = null;
      _base = null;
      _monthVersions.clear();
      _prefetchToken = Object();
      _prefetchReschedule = false;
      state = StatisticsState.initial();
      return;
    }
    final uidMonth = '$uid|$month';
    if (!force && _loadedUid == uid && _loadedMonth == month && state.hasLoaded) {
      return;
    }
    if (_loading && _loadingUidMonth == uidMonth && !force) return;
    final generation = ++_generation;
    final version = _monthVersion(month);
    _loading = true;
    _loadingUidMonth = uidMonth;
    state = state.copyWith(isLoading: true, clearError: true, offlineUnavailable: false);

    final store = ref.read(offlineStoreProvider);
    final inFlightKey = '$uid|$month';
    _inFlightMonths.add(inFlightKey);
    try {
      final cached = await _readCached(store, uid, month);
      if (!_isCurrentLoad(generation, uid, month, version)) return;

      final queue = await store.readQueue(uid);
      if (!_isCurrentLoad(generation, uid, month, version)) return;
      final known = await _knownFirstDate(store, uid, queue);
      if (!_isCurrentLoad(generation, uid, month, version)) return;

      if (ref.read(offlineStatusProvider).isOffline) {
        // Jalan pintas Rp0 hanya saat offline, hanya jika ada minimal satu
        // cache server (antrean tidak boleh jadi satu-satunya sumber), dan
        // bulan terpilih lebih awal dari firstTransactionDate gabungan.
        if (known.hasServerCache &&
            known.firstDate != null &&
            month.compareTo(monthOfDate(known.firstDate!)) < 0) {
          _applyBase(
            generation: generation,
            uid: uid,
            month: month,
            base: zeroTransactionStatistics(
              month: month,
              today: _today(),
              firstTransactionDate: known.firstDate,
            ),
            queue: queue,
            offlineUnavailable: false,
            error: null,
          );
          return;
        }
        _applyBase(
          generation: generation,
          uid: uid,
          month: month,
          base: cached,
          queue: queue,
          offlineUnavailable: cached == null,
          error: null,
        );
        return;
      }

      try {
        final today = _today();
        final remote = await ref.read(transactionsApiProvider).getStatistics(
              month: month,
              today: today,
            );
        if (!_isCurrentLoad(generation, uid, month, version)) return;
        await _saveCache(store, uid, month, remote);
        if (!_isCurrentLoad(generation, uid, month, version)) return;
        // Antrean dibaca ulang setelah request agar transaksi yang dicatat
        // saat request berjalan ikut ter-overlay.
        final freshQueue = await store.readQueue(uid);
        if (!_isCurrentLoad(generation, uid, month, version)) return;
        _applyBase(
          generation: generation,
          uid: uid,
          month: month,
          base: remote,
          queue: freshQueue,
          offlineUnavailable: false,
          error: null,
        );
      } catch (error) {
        if (!_isCurrentLoad(generation, uid, month, version)) return;
        if (isNetworkFailure(error)) {
          ref.read(offlineStatusProvider.notifier).reportOffline();
          final offlineQueue = await store.readQueue(uid);
          if (!_isCurrentLoad(generation, uid, month, version)) return;
          _applyBase(
            generation: generation,
            uid: uid,
            month: month,
            base: cached,
            queue: offlineQueue,
            offlineUnavailable: cached == null,
            error: null,
          );
        } else {
          state = state.copyWith(
            isLoading: false,
            error: error,
            hasLoaded: true,
            offlineUnavailable: false,
          );
        }
      }
    } finally {
      _inFlightMonths.remove(inFlightKey);
      _finishLoading(generation);
    }
  }

  Future<void> refresh() => load(force: true);

  /// Pull-to-refresh layar Statistik: satu siklus sync, lalu muat ulang hanya
  /// bila sinkronisasi belum menyegarkan cache bulan yang sedang dipilih.
  Future<void> refreshFromUser() async {
    final before = _lastSyncRefresh;
    await ref.read(offlineSyncControllerProvider.notifier).sync(forceRefresh: true);
    final uid = _uid;
    final month = state.selectedMonth;
    final after = _lastSyncRefresh;
    final refreshedBySync = uid != null &&
        after != null &&
        after.uid == uid &&
        after.months.contains(month) &&
        (before == null || !after.at.isAtSameMomentAs(before.at));
    if (!refreshedBySync) {
      await load(force: true);
    }
  }

  /// Hapus cache bulan lampau terdampak sebelum dimuat ulang, termasuk bulan
  /// yang lebih lama dari 12 bulan. Cache bulan berjalan sengaja dipertahankan.
  /// Bila transaksi mundur ke bulan lebih awal dari firstTransactionDate cache
  /// lama, firstTransactionDate cache yang tersisa ikut dimundurkan (divisor
  /// dihitung ulang) agar angka lama tidak tampil sebelum request selesai.
  Future<void> invalidatePastMonths(
    String uid,
    Set<String> affectedMonths,
  ) async {
    final currentMonth = monthOfDate(_today());
    final store = ref.read(offlineStoreProvider);
    final pastAffected = affectedMonths
        .where((month) => month.compareTo(currentMonth) < 0)
        .toList()
      ..sort();
    for (final month in pastAffected) {
      await store.deleteCache(uid, statisticsCacheKey(month));
      if (month == state.selectedMonth && uid == _uid) {
        _base = null;
        _loadedUid = null;
        _loadedMonth = null;
        _bumpMonthVersion(month);
        state = state.copyWith(
          clearBase: true,
          clearData: true,
          queue: await store.readQueue(uid),
          offlineUnavailable: false,
        );
      }
    }
    if (pastAffected.isEmpty) return;
    final earliestAffected = pastAffected.first;
    final known = await _knownFirstDate(store, uid, const []);
    if (!known.hasServerCache ||
        known.firstDate == null ||
        earliestAffected.compareTo(monthOfDate(known.firstDate!)) >= 0) {
      return;
    }
    final shiftedFirst = '$earliestAffected-01';
    for (var index = 0; index < 12; index++) {
      final month = shiftMonth(currentMonth, -index);
      final raw = await store.readCache(uid, statisticsCacheKey(month));
      if (raw == null) continue;
      final parsed = TransactionStatistics.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      if (parsed.month != month) continue;
      final aligned = withFirstTransactionDate(
        parsed,
        earliestDate(parsed.firstTransactionDate, shiftedFirst),
      );
      if (aligned.firstTransactionDate == parsed.firstTransactionDate &&
          aligned.threeMonths.divisor == parsed.threeMonths.divisor) {
        continue;
      }
      await _saveCache(store, uid, month, aligned);
      _bumpMonthVersion(month);
      if (month == state.selectedMonth && uid == _uid) {
        final queue = await store.readQueue(uid);
        _base = aligned;
        _loadedUid = uid;
        _loadedMonth = month;
        state = state.copyWith(
          base: aligned,
          queue: queue,
          data: computeStatisticsView(base: aligned, queue: queue, today: _today()),
          clearError: true,
          hasLoaded: true,
          offlineUnavailable: false,
        );
      }
    }
  }

  /// Dipanggil setelah sinkronisasi server sukses / mutasi server online.
  /// Untuk perubahan yang terkonfirmasi server, cache bulan lampau terdampak
  /// dihapus lebih dulu lalu bulan itu + 2 bulan sesudahnya dimuat ulang,
  /// bersama bulan berjalan & bulan terpilih. Best-effort: kegagalan statistik
  /// tidak boleh menggagalkan sinkronisasi/mutasi.
  Future<void> refreshAfterSync({
    String? uid,
    Set<String>? affectedMonths,
  }) async {
    final targetUid = uid ?? _uid;
    if (targetUid == null) return;
    final currentMonth = monthOfDate(_today());
    final changes = affectedMonths ?? const <String>{};
    if (changes.isNotEmpty) {
      await invalidatePastMonths(targetUid, changes);
    }
    final rawMonths = <String>{currentMonth, state.selectedMonth, ...changes};
    final months = rawMonths
        .where((month) => month.compareTo(currentMonth) <= 0)
        .toList();
    final store = ref.read(offlineStoreProvider);
    final api = ref.read(transactionsApiProvider);
    final refreshed = <String>{};
    String? latestFirstDate;
    for (final month in months) {
      if (!_isUid(targetUid)) return;
      final key = '$targetUid|$month';
      _inFlightMonths.add(key);
      final version = _monthVersion(month);
      try {
        final today = _today();
        final remote = await api.getStatistics(month: month, today: today);
        if (!_isUid(targetUid) || _monthVersion(month) != version) return;
        await _saveCache(store, targetUid, month, remote);
        if (!_isUid(targetUid)) return;
        // Hanya refreshAfterSync yang berhasil untuk bulan ini boleh membuang
        // load() lama; bila gagal, versi tidak naik dan load() tetap dipakai.
        _bumpMonthVersion(month);
        refreshed.add(month);
        latestFirstDate = remote.firstTransactionDate;
        if (month == state.selectedMonth && targetUid == _uid) {
          // Baca ulang antrean setelah request selesai agar transaksi yang
          // dicatat saat request berjalan ikut ter-overlay.
          final effectiveQueue = await store.readQueue(targetUid);
          if (!_isUid(targetUid) || month != state.selectedMonth) return;
          _base = remote;
          _loadedUid = targetUid;
          _loadedMonth = month;
          if (_loadingUidMonth == '$targetUid|$month') {
            _loading = false;
            _loadingUidMonth = null;
          }
          state = state.copyWith(
            base: remote,
            queue: effectiveQueue,
            data: computeStatisticsView(
              base: remote,
              queue: effectiveQueue,
              today: _today(),
            ),
            isLoading: false,
            clearError: true,
            hasLoaded: true,
            offlineUnavailable: false,
          );
        }
      } catch (_) {
        // Best-effort: jangan menggagalkan sinkronisasi/mutasi.
      } finally {
        _inFlightMonths.remove(key);
      }
    }
    if (refreshed.isNotEmpty) {
      _lastSyncRefresh = (at: DateTime.now(), uid: targetUid, months: refreshed);
      // Propagasi firstTransactionDate (bisa null bila semua transaksi dihapus)
      // ke seluruh cache milik akun tanpa request tambahan.
      await _propagateFirstDate(store, targetUid, latestFirstDate);
    }
    if (ref.mounted &&
        !ref.read(offlineSyncControllerProvider.notifier).isSyncing) {
      ensureBackgroundPrefetch();
    }
  }

  Future<void> recomputeFromQueue() async {
    if (!ref.mounted) return;
    final uid = _uid;
    if (uid == null) return;
    final month = state.selectedMonth;
    final version = _monthVersion(month);
    final base = _base ?? state.base;
    if (base == null || base.month != month) {
      final store = ref.read(offlineStoreProvider);
      final cached = await _readCached(store, uid, month);
      final queue = await store.readQueue(uid);
      if (!ref.mounted ||
          uid != _uid ||
          month != state.selectedMonth ||
          _monthVersion(month) != version) {
        return;
      }
      if (cached == null) {
        final known = await _knownFirstDate(store, uid, queue);
        if (!ref.mounted ||
            uid != _uid ||
            month != state.selectedMonth ||
            _monthVersion(month) != version) {
          return;
        }
        if (ref.read(offlineStatusProvider).isOffline &&
            known.hasServerCache &&
            known.firstDate != null &&
            month.compareTo(monthOfDate(known.firstDate!)) < 0) {
          final zero = zeroTransactionStatistics(
            month: month,
            today: _today(),
            firstTransactionDate: known.firstDate,
          );
          _base = zero;
          _loadedUid = uid;
          _loadedMonth = month;
          state = state.copyWith(
            base: zero,
            queue: queue,
            data: computeStatisticsView(base: zero, queue: queue, today: _today()),
            hasLoaded: true,
            offlineUnavailable: false,
            clearError: true,
          );
          return;
        }
        state = state.copyWith(queue: queue, hasLoaded: state.hasLoaded);
        return;
      }
      _base = cached;
      _loadedUid = uid;
      _loadedMonth = month;
      state = state.copyWith(
        base: cached,
        queue: queue,
        data: computeStatisticsView(base: cached, queue: queue, today: _today()),
        hasLoaded: true,
        offlineUnavailable: false,
        clearError: true,
      );
      return;
    }
    final queue = await ref.read(offlineStoreProvider).readQueue(uid);
    if (!ref.mounted ||
        uid != _uid ||
        month != state.selectedMonth ||
        _monthVersion(month) != version) {
      return;
    }
    state = state.copyWith(
      queue: queue,
      base: base,
      data: computeStatisticsView(base: base, queue: queue, today: _today()),
      hasLoaded: true,
      offlineUnavailable: false,
      clearError: true,
    );
  }

  void clear() {
    _generation++;
    _loading = false;
    _loadingUidMonth = null;
    _loadedUid = null;
    _loadedMonth = null;
    _base = null;
    _monthVersions.clear();
    _lastSyncRefresh = null;
    _prefetchToken = Object();
    _prefetchReschedule = false;
    state = StatisticsState.initial();
  }

  String? _currentUid() => ref.read(authGatewayProvider).currentUser?.uid;

  void _applyBase({
    required int generation,
    required String uid,
    required String month,
    required TransactionStatistics? base,
    required List<QueuedTransaction> queue,
    required bool offlineUnavailable,
    required Object? error,
  }) {
    if (!_isCurrent(generation, uid, month)) return;
    _loadedUid = uid;
    _loadedMonth = month;
    _base = base;
    state = state.copyWith(
      base: base,
      clearBase: base == null,
      queue: queue,
      data: base == null
          ? null
          : computeStatisticsView(base: base, queue: queue, today: _today()),
      clearData: base == null,
      isLoading: false,
      error: error,
      clearError: error == null,
      hasLoaded: true,
      offlineUnavailable: offlineUnavailable,
    );
  }

  void _finishLoading(int generation) {
    if (generation == _generation) {
      _loading = false;
      _loadingUidMonth = null;
    }
  }

  /// Prefetch 12 bulan di belakang layar setelah sinkronisasi selesai.
  /// Tidak pernah di-await, satu loop aktif per akun, berhenti bila jaringan
  /// gagal / akun berganti / sinkronisasi mulai lagi.
  bool _prefetchActive(String uid, Object token) =>
      ref.mounted && identical(_prefetchToken, token) && _isUid(uid);

  void ensureBackgroundPrefetch() {
    if (!ref.mounted) return;
    final uid = _uid;
    if (uid == null || ref.read(offlineStatusProvider).isOffline) return;
    if (ref.read(offlineSyncControllerProvider.notifier).isSyncing) return;
    if (_prefetchRunning) {
      if (_prefetchUid != uid) _prefetchReschedule = true;
      return;
    }
    _prefetchRunning = true;
    _prefetchUid = uid;
    final token = Object();
    _prefetchToken = token;
    unawaited(_runPrefetch(uid, token));
  }

  Future<void> _runPrefetch(String uid, Object token) async {
    final store = ref.read(offlineStoreProvider);
    final api = ref.read(transactionsApiProvider);
    try {
      final today = _today();
      final currentMonth = monthOfDate(today);
      // Bulan berjalan lebih dulu, lalu 11 bulan sebelumnya.
      final months = List<String>.generate(
        12,
        (index) => shiftMonth(currentMonth, -index),
      );
      for (final month in months) {
        if (!_prefetchActive(uid, token) ||
            ref.read(offlineStatusProvider).isOffline ||
            ref.read(offlineSyncControllerProvider.notifier).isSyncing) {
          return;
        }
        final cached = await _readCached(store, uid, month);
        if (!_prefetchActive(uid, token)) return;
        final queue = await store.readQueue(uid);
        if (!_prefetchActive(uid, token)) return;
        final known = await _knownFirstDate(store, uid, queue);
        if (!_prefetchActive(uid, token)) return;
        // firstTransactionDate null (tidak ada transaksi server) dan antrean
        // kosong -> semua bulan 0, hentikan prefetch.
        if (known.hasDate && known.firstDate == null && queue.isEmpty) return;
        if (known.hasDate &&
            known.firstDate != null &&
            month.compareTo(monthOfDate(known.firstDate!)) < 0) {
          continue;
        }
        if (cached != null) continue;
        final key = '$uid|$month';
        if (_inFlightMonths.contains(key)) continue;
        _inFlightMonths.add(key);
        final version = _monthVersion(month);
        try {
          final remote = await api.getStatistics(month: month, today: today);
          if (!_prefetchActive(uid, token) ||
              _monthVersion(month) != version) {
            return;
          }
          await _saveCache(store, uid, month, remote);
          if (!_prefetchActive(uid, token) ||
              _monthVersion(month) != version) {
            return;
          }
          await _propagateFirstDate(store, uid, remote.firstTransactionDate);
        } on BackendFailure catch (error) {
          if (_prefetchActive(uid, token) && isNetworkFailure(error)) {
            ref.read(offlineStatusProvider.notifier).reportOffline();
            return;
          }
          // Error non-jaringan: lewati bulan ini, lanjut ke berikutnya.
        } catch (_) {
          return;
        } finally {
          _inFlightMonths.remove(key);
        }
      }
    } finally {
      if (ref.mounted && identical(_prefetchToken, token)) {
        _prefetchRunning = false;
        _prefetchUid = null;
        _prefetchToken = null;
        if (_prefetchReschedule) {
          _prefetchReschedule = false;
          ensureBackgroundPrefetch();
        }
      }
    }
  }

  Future<({bool hasServerCache, bool hasDate, String? firstDate})>
      _knownFirstDate(
    OfflineStore store,
    String uid,
    List<QueuedTransaction> queue,
  ) async {
    var hasServerCache = false;
    var hasDate = false;
    String? firstDate;
    final currentMonth = monthOfDate(_today());
    for (var index = 0; index < 12; index++) {
      final cached = await _readCached(
        store,
        uid,
        shiftMonth(currentMonth, -index),
      );
      if (cached == null) continue;
      hasServerCache = true;
      hasDate = true;
      firstDate = earliestDate(firstDate, cached.firstTransactionDate);
    }
    final today = _today();
    for (final item in queue) {
      if (!countsTowardBalance(item.status) || item.serverConfirmed) continue;
      if (item.date.compareTo(today) > 0) continue;
      hasDate = true;
      firstDate = earliestDate(firstDate, item.date);
    }
    return (
      hasServerCache: hasServerCache,
      hasDate: hasDate,
      firstDate: firstDate,
    );
  }

  Future<void> _propagateFirstDate(
    OfflineStore store,
    String uid,
    String? firstDate,
  ) async {
    final currentMonth = monthOfDate(_today());
    for (var index = 0; index < 12; index++) {
      final month = shiftMonth(currentMonth, -index);
      final raw = await store.readCache(uid, statisticsCacheKey(month));
      if (raw == null) continue;
      final parsed = TransactionStatistics.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      if (parsed.month != month) continue;
      final aligned = withFirstTransactionDate(parsed, firstDate);
      if (aligned.firstTransactionDate == parsed.firstTransactionDate &&
          aligned.threeMonths.divisor == parsed.threeMonths.divisor) {
        continue;
      }
      await _saveCache(store, uid, month, aligned);
    }
  }

  Future<TransactionStatistics?> _readCached(
    OfflineStore store,
    String uid,
    String month,
  ) async {
    final raw = await store.readCache(uid, statisticsCacheKey(month));
    if (raw == null) return null;
    final parsed = TransactionStatistics.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    );
    // Tampilkan cache hanya jika benar-benar milik bulan yang diminta.
    return parsed.month == month ? parsed : null;
  }

  Future<void> _saveCache(
    OfflineStore store,
    String uid,
    String month,
    TransactionStatistics stats,
  ) async {
    await store.saveCache(
      uid,
      statisticsCacheKey(month),
      jsonEncode(stats.toJson()),
    );
    if (ref.mounted) {
      ref.read(statisticsCacheRevisionProvider.notifier).bump();
    }
  }
}

final statisticsControllerProvider =
    NotifierProvider<StatisticsController, StatisticsState>(
  StatisticsController.new,
);

/// Data rata-rata bulan berjalan untuk Beranda (hanya-baca, tanpa fetch baru).
class HomeAveragesState {
  const HomeAveragesState({this.uid, this.data, this.hasCache = false});

  final String? uid;
  final StatisticsViewData? data;
  final bool hasCache;
}

/// Hanya-baca: watch uid, antrean, dan revisi cache statistik; baca cache
/// statistik bulan berjalan + antrean dari OfflineStore, lalu computeStatisticsView.
/// Tanpa fetch/orkestrasi baru.
final homeAveragesProvider = FutureProvider<HomeAveragesState>((ref) async {
  // Rebuild saat auth/antrean/cache statistik berubah.
  final authUser = ref.watch(authStateChangesProvider).asData?.value;
  ref.watch(queueRevisionProvider);
  ref.watch(statisticsCacheRevisionProvider);
  final uid = authUser?.uid ?? ref.read(authGatewayProvider).currentUser?.uid;
  if (uid == null) return const HomeAveragesState();
  final store = ref.read(offlineStoreProvider);
  final month = monthOfDate(DateFormatter.todayYmd());
  final raw = await store.readCache(uid, statisticsCacheKey(month));
  if (raw == null) return HomeAveragesState(uid: uid);
  final stats = TransactionStatistics.fromJson(
    jsonDecode(raw) as Map<String, dynamic>,
  );
  if (stats.month != month) return HomeAveragesState(uid: uid);
  final queue = await store.readQueue(uid);
  return HomeAveragesState(
    uid: uid,
    hasCache: true,
    data: computeStatisticsView(
      base: stats,
      queue: queue,
      today: DateFormatter.todayYmd(),
    ),
  );
});

