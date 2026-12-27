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
  TransactionStatistics? _base;
  ({DateTime at, String uid, Set<String> months})? _lastSyncRefresh;

  @override
  StatisticsState build() {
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

  bool _isCurrent(int generation, String uid, String month) {
    return generation == _generation &&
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
    try {
      final cached = await _readCached(store, uid, month);
      if (!_isCurrentLoad(generation, uid, month, version)) return;

      if (ref.read(offlineStatusProvider).isOffline) {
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

  /// Dipanggil setelah sinkronisasi server sukses / mutasi server online.
  /// Memuat ulang dan menyimpan cache statistik bulan berjalan dan bulan yang
  /// sedang dipilih (jika berbeda) walau layar Statistik belum pernah dibuka,
  /// agar overlay tidak memakai cache lama setelah item antrean dihapus.
  /// Kegagalan memuat statistik tidak boleh menggagalkan sinkronisasi/mutasi.
  Future<void> refreshAfterSync({String? uid}) async {
    final targetUid = uid ?? _uid;
    if (targetUid == null) return;
    final currentMonth = monthOfDate(_today());
    final months = <String>{currentMonth, state.selectedMonth};
    final store = ref.read(offlineStoreProvider);
    final api = ref.read(transactionsApiProvider);
    final refreshed = <String>{};
    for (final month in months) {
      if (_currentUid() != targetUid) return;
      try {
        final today = _today();
        final remote = await api.getStatistics(month: month, today: today);
        if (_currentUid() != targetUid) return;
        await _saveCache(store, targetUid, month, remote);
        if (_currentUid() != targetUid) return;
        // Hanya refreshAfterSync yang berhasil untuk bulan ini boleh membuang
        // load() lama; bila gagal, versi tidak naik dan load() tetap dipakai.
        _bumpMonthVersion(month);
        refreshed.add(month);
        if (month == state.selectedMonth && targetUid == _uid) {
          // Baca ulang antrean setelah request selesai agar transaksi yang
          // dicatat saat request berjalan ikut ter-overlay.
          final effectiveQueue = await store.readQueue(targetUid);
          if (_currentUid() != targetUid || month != state.selectedMonth) return;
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
      }
    }
    if (refreshed.isNotEmpty) {
      _lastSyncRefresh = (at: DateTime.now(), uid: targetUid, months: refreshed);
    }
  }

  Future<void> recomputeFromQueue() async {
    final uid = _uid;
    if (uid == null) return;
    final month = state.selectedMonth;
    final version = _monthVersion(month);
    final base = _base ?? state.base;
    if (base == null || base.month != month) {
      final store = ref.read(offlineStoreProvider);
      final cached = await _readCached(store, uid, month);
      final queue = await store.readQueue(uid);
      if (uid != _uid ||
          month != state.selectedMonth ||
          _monthVersion(month) != version) {
        return;
      }
      if (cached == null) {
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
    if (uid != _uid ||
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
  ) {
    return store.saveCache(
      uid,
      statisticsCacheKey(month),
      jsonEncode(stats.toJson()),
    );
  }
}

final statisticsControllerProvider =
    NotifierProvider<StatisticsController, StatisticsState>(
  StatisticsController.new,
);
