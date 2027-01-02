import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/offline/offline_providers.dart';
import '../../auth/data/auth_gateway.dart';
import '../../auth/providers/auth_providers.dart';
import '../../savings/models/queued_savings.dart';
import '../../savings/models/savings_entry_page.dart';
import '../../savings/models/savings_target.dart';
import '../../statistics/providers/statistics_providers.dart';
import '../../statistics/utils/statistics_calculator.dart';
import '../data/transactions_api.dart';
import '../models/offline_snapshot.dart';
import '../models/queued_transaction.dart';
import '../models/transaction.dart';
import '../models/transaction_page.dart';
import '../models/transaction_summary.dart';
import 'offline_sync_controller.dart';

const int kRecentTransactionsLimit = 5;
const int kTransactionsPageLimit = 20;

enum TransactionFilter { all, income, expense }

extension TransactionFilterX on TransactionFilter {
  TransactionType? get type {
    switch (this) {
      case TransactionFilter.all:
        return null;
      case TransactionFilter.income:
        return TransactionType.income;
      case TransactionFilter.expense:
        return TransactionType.expense;
    }
  }

  String get label {
    switch (this) {
      case TransactionFilter.all:
        return 'Semua';
      case TransactionFilter.income:
        return 'Masuk';
      case TransactionFilter.expense:
        return 'Keluar';
    }
  }
}

class QueueBusyFailure implements Exception {
  const QueueBusyFailure();
}

class OfflineMutationFailure implements Exception {
  const OfflineMutationFailure();
}

class OfflineLoadMoreFailure implements Exception {
  const OfflineLoadMoreFailure();
}

/// Data gabungan cache + antrean untuk satu akun.
class OfflineViewData {
  const OfflineViewData({
    this.snapshot,
    this.queue = const [],
    this.savingsQueue = const [],
  });

  final OfflineSnapshot? snapshot;
  final List<QueuedTransaction> queue;
  final List<SavingsQueueItem> savingsQueue;
}

bool isNetworkFailure(Object? error) =>
    error is BackendFailure && error.statusCode == null;

/// Opsi A: hanya `pending`/`sending` yang masuk saldo sementara;
/// item `failed` tetap tampil untuk diperbaiki/dihapus, tetapi tidak dihitung.
bool countsTowardBalance(QueueStatus status) =>
    status == QueueStatus.pending || status == QueueStatus.sending;

int failedQueueCount(List<QueuedTransaction> queue) =>
    queue.where((e) => e.status == QueueStatus.failed).length;

TransactionSummary effectiveSummary(
  TransactionSummary? base,
  List<QueuedTransaction> queue, {
  List<SavingsQueueItem> savingsQueue = const [],
}) {
  var income = base?.totalIncome ?? 0;
  var expense = base?.totalExpense ?? 0;
  for (final item in queue) {
    if (!countsTowardBalance(item.status) || item.serverConfirmed) continue;
    if (item.type == TransactionType.income) {
      income += item.amount;
    } else {
      expense += item.amount;
    }
  }
  var totalSavings = base?.totalSavings ?? 0;
  for (final item in savingsQueue) {
    if (!countsTowardBalance(item.status) || item.serverConfirmed) continue;
    // Setor menahan uang dari saldo tersedia, tarik mengembalikannya.
    // Hapus setoran mengembalikan uang, hapus tarik menahannya kembali.
    final isDeposit = item.type == 'deposit';
    switch (item.operation) {
      case SavingsOperation.createEntry:
        totalSavings += isDeposit ? item.amount : -item.amount;
      case SavingsOperation.deleteEntry:
        totalSavings += isDeposit ? -item.amount : item.amount;
      case SavingsOperation.createTarget:
      case SavingsOperation.deleteTarget:
        break;
    }
  }
  return TransactionSummary(
    totalIncome: income,
    totalExpense: expense,
    totalSavings: totalSavings,
    balance: income - expense - totalSavings,
  );
}

/// `savedAmount` sementara satu target: nilai server + overlay entri di antrean
/// yang belum terkonfirmasi (tidak menghitung `failed`, `pending_delete`, dan
/// `serverConfirmed`).
int effectiveSavedAmount(
  int serverSavedAmount,
  String targetId,
  List<SavingsQueueItem> savingsQueue,
) {
  var saved = serverSavedAmount;
  for (final item in savingsQueue) {
    if (item.targetId != targetId ||
        !countsTowardBalance(item.status) ||
        item.serverConfirmed) {
      continue;
    }
    final isDeposit = item.type == 'deposit';
    switch (item.operation) {
      case SavingsOperation.createEntry:
        saved += isDeposit ? item.amount : -item.amount;
      case SavingsOperation.deleteEntry:
        saved += isDeposit ? -item.amount : item.amount;
      case SavingsOperation.createTarget:
      case SavingsOperation.deleteTarget:
        break;
    }
  }
  return saved;
}

List<TransactionItem> mergeTransactionItems(
  List<TransactionItem> serverItems,
  List<QueuedTransaction> queue, {
  TransactionFilter filter = TransactionFilter.all,
  int? limit,
}) {
  final serverIds = serverItems.map((e) => e.id).toSet();
  final merged = <TransactionItem>[
    for (final item in serverItems)
      if (filter.type == null || item.type == filter.type) item,
    for (final item in queue)
      if (item.status != QueueStatus.pendingDelete &&
          !serverIds.contains(item.id) &&
          (filter.type == null || item.type == filter.type))
        item.toTransactionItem(),
  ];
  merged.sort((a, b) {
    final dateCmp = b.date.compareTo(a.date);
    if (dateCmp != 0) return dateCmp;
    final createdCmp = b.createdAt.compareTo(a.createdAt);
    if (createdCmp != 0) return createdCmp;
    return b.id.compareTo(a.id);
  });
  return limit == null ? merged : merged.take(limit).toList();
}

bool sameTransactionContent(TransactionItem server, QueuedTransaction local) =>
    server.type == local.type &&
    server.amount == local.amount &&
    server.description == local.description &&
    server.date == local.date;

Future<OfflineViewData> readOfflineView(Ref ref, String uid) async {
  final store = ref.read(offlineStoreProvider);
  final results = await Future.wait([
    store.readSnapshot(uid),
    store.readQueue(uid),
    store.readSavingsQueue(uid),
  ]);
  return OfflineViewData(
    snapshot: results[0] as OfflineSnapshot?,
    queue: results[1] as List<QueuedTransaction>,
    savingsQueue: results[2] as List<SavingsQueueItem>,
  );
}

/// Menyimpan satu bagian snapshot tanpa menimpa bagian lain, dalam satu
/// transaksi DB agar cache tetap konsisten saat some controller selesai lebih dulu.
Future<void> saveSnapshotPart(
  Ref ref,
  String uid, {
  TransactionSummary? summary,
  List<TransactionItem>? recent,
  TransactionPage? historyFirstPage,
  List<SavingsTarget>? savingsTargets,
  Map<String, SavingsEntryPage>? savingsEntryFirstPages,
}) async {
  final now = DateTime.now();
  await ref.read(offlineStoreProvider).transaction((txn) async {
    final current = await txn.readSnapshot(uid);
    final mergedSavingsEntryFirstPages = savingsEntryFirstPages == null
        ? current?.savingsEntryFirstPages
        : <String, SavingsEntryPage>{
            ...?current?.savingsEntryFirstPages,
            ...savingsEntryFirstPages,
          };

    await txn.saveSnapshot(
      uid,
      OfflineSnapshot(
        summary: summary ?? current?.summary,
        recent: recent ?? current?.recent,
        historyFirstPage: historyFirstPage ?? current?.historyFirstPage,
        savingsTargets: savingsTargets ?? current?.savingsTargets,
        savingsEntryFirstPages: mergedSavingsEntryFirstPages,
        cachedAt: now,
      ),
    );
  });
  ref.read(offlineStatusProvider.notifier).setCachedAt(now);
}

class TransactionListState {
  const TransactionListState({
    this.items = const [],
    this.nextCursor,
    this.isLoading = false,
    this.isLoadingMore = false,
    this.error,
    this.hasLoaded = false,
  });

  final List<TransactionItem> items;
  final String? nextCursor;
  final bool isLoading;
  final bool isLoadingMore;
  final Object? error;
  final bool hasLoaded;

  bool get hasMore => nextCursor != null;

  TransactionListState copyWith({
    List<TransactionItem>? items,
    String? nextCursor,
    bool clearCursor = false,
    bool? isLoading,
    bool? isLoadingMore,
    Object? error,
    bool clearError = false,
    bool? hasLoaded,
  }) {
    return TransactionListState(
      items: items ?? this.items,
      nextCursor: clearCursor ? null : (nextCursor ?? this.nextCursor),
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      error: clearError ? null : (error ?? this.error),
      hasLoaded: hasLoaded ?? this.hasLoaded,
    );
  }
}

class TransactionSummaryController extends Notifier<AsyncValue<TransactionSummary>> {
  String? _loadedUid;
  String? _loadingUid;
  bool _loading = false;
  int _generation = 0;
  TransactionSummary? _lastServerSummary;

  @override
  AsyncValue<TransactionSummary> build() {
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
      (_, _) => Future.microtask(() => _onQueueChanged()),
    );
    ref.onDispose(() {
      authSub.close();
      queueSub.close();
    });
    return const AsyncData<TransactionSummary>(TransactionSummary.zero);
  }

  String? get _uid => ref.read(authGatewayProvider).currentUser?.uid;

  /// True hanya pada pemuatan pertama untuk akun ini, bukan saat refresh.
  bool get isFirstLoad => state.isLoading && _loadedUid == null;

  /// True selama pemuatan pertama akun ini belum selesai (data/error/offline).
  bool get isFirstLoadPending => _loadedUid == null && _uid != null;

  Future<void> _handleAuthChanged(String? uid) async {
    if (_loading && _loadingUid == uid && _loadedUid != uid) return;
    _generation++;
    _loading = false;
    _loadingUid = null;
    _loadedUid = null;
    _lastServerSummary = null;
    state = const AsyncData<TransactionSummary>(TransactionSummary.zero);
    if (uid == null || ref.read(registrationInProgressProvider)) return;
    await load(force: true);
  }

  Future<void> _onQueueChanged() async {
    final uid = _uid;
    if (uid == null || _loadedUid != uid) return;
    final data = await readOfflineView(ref, uid);
    if (uid != _uid || _loadedUid != uid) return;
    recompute(
      data.queue,
      snapshot: data.snapshot,
      savingsQueue: data.savingsQueue,
    );
  }

  Future<void> load({bool force = false}) async {
    final uid = _uid;
    if (uid == null) {
      _generation++;
      _loading = false;
      _loadingUid = null;
      _loadedUid = null;
      _lastServerSummary = null;
      state = const AsyncData<TransactionSummary>(TransactionSummary.zero);
      return;
    }
    if (!force && _loadedUid == uid && state.hasValue) return;
    if (_loading && !force) return;
    final generation = ++_generation;
    _loading = true;
    _loadingUid = uid;
    state = const AsyncLoading<TransactionSummary>();
    try {
      final data = await readOfflineView(ref, uid);
      if (generation != _generation || _uid != uid) return;
      final summary = await ref.read(transactionsApiProvider).getSummary();
      if (generation != _generation || _uid != uid) return;
      _lastServerSummary = summary;
      _loadedUid = uid;
      state = AsyncData<TransactionSummary>(
        effectiveSummary(
          summary,
          data.queue,
          savingsQueue: data.savingsQueue,
        ),
      );
      await saveSnapshotPart(ref, uid, summary: summary);
    } catch (error, stackTrace) {
      if (generation != _generation || _uid != uid) return;
      final data = await readOfflineView(ref, uid);
      if (generation != _generation || _uid != uid) return;
      final cached = data.snapshot?.summary;
      if (isNetworkFailure(error) && cached != null) {
        ref.read(offlineStatusProvider.notifier).reportOffline(
              cachedAt: data.snapshot!.cachedAt,
            );
        _loadedUid = uid;
        state = AsyncData<TransactionSummary>(
          effectiveSummary(
            cached,
            data.queue,
            savingsQueue: data.savingsQueue,
          ),
        );
      } else {
        state = AsyncError<TransactionSummary>(error, stackTrace);
      }
    } finally {
      if (generation == _generation) {
        _loading = false;
        _loadingUid = null;
      }
    }
  }

  Future<void> refresh() => load(force: true);

  void applyServerData(
    TransactionSummary base,
    List<QueuedTransaction> queue, {
    List<SavingsQueueItem> savingsQueue = const [],
  }) {
    // Respons snapshot dari sinkronisasi lebih baru dari request in-flight;
    // batalkan generasi lama agar error/responsnya tidak menimpa data baru.
    _generation++;
    _loading = false;
    _loadedUid = _uid;
    _lastServerSummary = base;
    state = AsyncData<TransactionSummary>(
      effectiveSummary(base, queue, savingsQueue: savingsQueue),
    );
  }

  void recompute(
    List<QueuedTransaction> queue, {
    OfflineSnapshot? snapshot,
    List<SavingsQueueItem> savingsQueue = const [],
  }) {
    final base = _lastServerSummary ?? snapshot?.summary;
    if (base == null) return;
    state = AsyncData<TransactionSummary>(
      effectiveSummary(base, queue, savingsQueue: savingsQueue),
    );
  }

  void clear() {
    _generation++;
    _loading = false;
    _loadedUid = null;
    _lastServerSummary = null;
    state = const AsyncData<TransactionSummary>(TransactionSummary.zero);
  }
}

class RecentTransactionsController extends Notifier<AsyncValue<List<TransactionItem>>> {
  String? _loadedUid;
  String? _loadingUid;
  bool _loading = false;
  int _generation = 0;
  List<TransactionItem>? _lastServerItems;

  @override
  AsyncValue<List<TransactionItem>> build() {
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
      (_, _) => Future.microtask(() => _onQueueChanged()),
    );
    ref.onDispose(() {
      authSub.close();
      queueSub.close();
    });
    return const AsyncData<List<TransactionItem>>(<TransactionItem>[]);
  }

  String? get _uid => ref.read(authGatewayProvider).currentUser?.uid;

  /// True hanya pada pemuatan pertama untuk akun ini, bukan saat refresh.
  bool get isFirstLoad => state.isLoading && _loadedUid == null;

  /// True selama pemuatan pertama akun ini belum selesai (data/error/offline).
  bool get isFirstLoadPending => _loadedUid == null && _uid != null;

  Future<void> _handleAuthChanged(String? uid) async {
    if (_loading && _loadingUid == uid && _loadedUid != uid) return;
    _generation++;
    _loading = false;
    _loadingUid = null;
    _loadedUid = null;
    _lastServerItems = null;
    state = const AsyncData<List<TransactionItem>>(<TransactionItem>[]);
    if (uid == null || ref.read(registrationInProgressProvider)) return;
    await load(force: true);
  }

  Future<void> _onQueueChanged() async {
    final uid = _uid;
    if (uid == null || _loadedUid != uid) return;
    final data = await readOfflineView(ref, uid);
    if (uid != _uid || _loadedUid != uid) return;
    recompute(data.queue, snapshot: data.snapshot);
  }

  Future<void> load({bool force = false}) async {
    final uid = _uid;
    if (uid == null) {
      _generation++;
      _loading = false;
      _loadingUid = null;
      _loadedUid = null;
      _lastServerItems = null;
      state = const AsyncData<List<TransactionItem>>(<TransactionItem>[]);
      return;
    }
    if (!force && _loadedUid == uid && state.hasValue) return;
    if (_loading && !force) return;
    final generation = ++_generation;
    _loading = true;
    _loadingUid = uid;
    state = const AsyncLoading<List<TransactionItem>>();
    try {
      final data = await readOfflineView(ref, uid);
      if (generation != _generation || _uid != uid) return;
      final page = await ref
          .read(transactionsApiProvider)
          .listTransactions(limit: kRecentTransactionsLimit);
      if (generation != _generation || _uid != uid) return;
      _lastServerItems = page.items;
      _loadedUid = uid;
      state = AsyncData<List<TransactionItem>>(
        mergeTransactionItems(
          page.items,
          data.queue,
          limit: kRecentTransactionsLimit,
        ),
      );
      await saveSnapshotPart(ref, uid, recent: page.items);
    } catch (error, stackTrace) {
      if (generation != _generation || _uid != uid) return;
      final data = await readOfflineView(ref, uid);
      if (generation != _generation || _uid != uid) return;
      final cached = data.snapshot?.recent;
      if (isNetworkFailure(error) && cached != null) {
        ref.read(offlineStatusProvider.notifier).reportOffline(
              cachedAt: data.snapshot!.cachedAt,
            );
        _loadedUid = uid;
        state = AsyncData<List<TransactionItem>>(
          mergeTransactionItems(
            cached,
            data.queue,
            limit: kRecentTransactionsLimit,
          ),
        );
      } else {
        state = AsyncError<List<TransactionItem>>(error, stackTrace);
      }
    } finally {
      if (generation == _generation) {
        _loading = false;
        _loadingUid = null;
      }
    }
  }

  Future<void> refresh() => load(force: true);

  void applyServerData(
    List<TransactionItem> base,
    List<QueuedTransaction> queue,
  ) {
    _generation++;
    _loading = false;
    _loadedUid = _uid;
    _lastServerItems = base;
    state = AsyncData<List<TransactionItem>>(
      mergeTransactionItems(base, queue, limit: kRecentTransactionsLimit),
    );
  }

  void recompute(
    List<QueuedTransaction> queue, {
    OfflineSnapshot? snapshot,
  }) {
    final base = _lastServerItems ?? snapshot?.recent;
    if (base == null) return;
    state = AsyncData<List<TransactionItem>>(
      mergeTransactionItems(base, queue, limit: kRecentTransactionsLimit),
    );
  }

  void clear() {
    _generation++;
    _loading = false;
    _loadedUid = null;
    _lastServerItems = null;
    state = const AsyncData<List<TransactionItem>>(<TransactionItem>[]);
  }
}

class TransactionsListController extends Notifier<TransactionListState> {
  String? _loadedUid;
  String? _loadingUid;
  TransactionFilter _filter = TransactionFilter.all;
  bool _loading = false;
  bool _loadingMore = false;
  int _generation = 0;
  TransactionPage? _lastFirstPage;

  TransactionFilter get filter => _filter;

  @override
  TransactionListState build() {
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
      (_, _) => Future.microtask(() => _onQueueChanged()),
    );
    ref.onDispose(() {
      authSub.close();
      queueSub.close();
    });
    return const TransactionListState();
  }

  String? get _uid => ref.read(authGatewayProvider).currentUser?.uid;
  TransactionsApi get _api => ref.read(transactionsApiProvider);

  void _invalidate() {
    _generation++;
    _loading = false;
    _loadingUid = null;
    _loadingMore = false;
  }

  Future<void> _handleAuthChanged(String? uid) async {
    if (_loading && _loadingUid == uid && _loadedUid != uid) return;
    _invalidate();
    _loadedUid = null;
    _lastFirstPage = null;
    _filter = TransactionFilter.all;
    state = const TransactionListState();
    if (uid == null || ref.read(registrationInProgressProvider)) return;
    await load(force: true);
  }

  Future<void> _onQueueChanged() async {
    final uid = _uid;
    if (uid == null || _loadedUid != uid) return;
    final data = await readOfflineView(ref, uid);
    if (uid != _uid || _loadedUid != uid) return;
    recompute(data.queue, snapshot: data.snapshot);
  }

  Future<void> load({bool force = false}) async {
    final uid = _uid;
    if (uid == null) {
      _invalidate();
      _loadedUid = null;
      _lastFirstPage = null;
      state = const TransactionListState();
      return;
    }
    if (!force && _loadedUid == uid && state.hasLoaded) return;
    if (_loading && !force) return;
    final generation = ++_generation;
    _loading = true;
    _loadingUid = uid;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final data = await readOfflineView(ref, uid);
      if (generation != _generation || _uid != uid) return;
      final page = await _api.listTransactions(
        type: _filter.type,
        limit: kTransactionsPageLimit,
      );
      if (generation != _generation || _uid != uid) return;
      _loadedUid = uid;
      final isAll = _filter == TransactionFilter.all;
      _lastFirstPage = page;
      state = TransactionListState(
        items: mergeTransactionItems(
          page.items,
          data.queue,
          filter: _filter,
        ),
        nextCursor: page.nextCursor,
        isLoading: false,
        isLoadingMore: false,
        hasLoaded: true,
      );
      if (isAll) {
        await saveSnapshotPart(ref, uid, historyFirstPage: page);
      }
    } catch (error) {
      if (generation != _generation || _uid != uid) return;
      final data = await readOfflineView(ref, uid);
      if (generation != _generation || _uid != uid) return;
      final cached = data.snapshot?.historyFirstPage;
      if (isNetworkFailure(error) && cached != null) {
        ref.read(offlineStatusProvider.notifier).reportOffline(
              cachedAt: data.snapshot!.cachedAt,
            );
        _loadedUid = uid;
        _lastFirstPage = cached;
        state = TransactionListState(
          items: mergeTransactionItems(
            cached.items,
            data.queue,
            filter: _filter,
          ),
          isLoading: false,
          hasLoaded: true,
        );
      } else {
        state = state.copyWith(
          isLoading: false,
          error: error,
          hasLoaded: true,
        );
      }
    } finally {
      if (generation == _generation) {
        _loading = false;
        _loadingUid = null;
      }
    }
  }

  Future<void> refresh() async {
    _invalidate();
    _loadedUid = null;
    await load(force: true);
  }

  Future<void> setFilter(TransactionFilter filter) async {
    if (_filter == filter && state.hasLoaded && !_loading && !_loadingMore) {
      return;
    }
    _filter = filter;
    _invalidate();
    _loadedUid = null;
    state = const TransactionListState();
    final uid = _uid;
    if (uid != null && ref.read(offlineStatusProvider).isOffline) {
      final data = await readOfflineView(ref, uid);
      final cached = data.snapshot?.historyFirstPage;
      if (cached != null && uid == _uid) {
        _loadedUid = uid;
        _lastFirstPage = cached;
        state = TransactionListState(
          items: mergeTransactionItems(
            cached.items,
            data.queue,
            filter: filter,
          ),
          hasLoaded: true,
        );
        return;
      }
    }
    await load(force: true);
  }

  Future<void> loadMore() async {
    final uid = _uid;
    if (uid == null) return;
    if (ref.read(offlineStatusProvider).isOffline) {
      state = state.copyWith(error: const OfflineLoadMoreFailure());
      return;
    }
    if (_loading || _loadingMore) return;
    if (!state.hasMore || state.isLoading) return;
    final cursor = state.nextCursor;
    if (cursor == null) return;
    final generation = _generation;
    final filter = _filter;
    _loadingMore = true;
    state = state.copyWith(isLoadingMore: true, clearError: true);
    try {
      final page = await _api.listTransactions(
        type: filter.type,
        limit: kTransactionsPageLimit,
        cursor: cursor,
      );
      if (generation != _generation || _uid != uid || _filter != filter) {
        return;
      }
      final existingIds = state.items.map((e) => e.id).toSet();
      final merged = <TransactionItem>[
        ...state.items,
        ...page.items.where((e) => !existingIds.contains(e.id)),
      ];
      state = state.copyWith(
        items: merged,
        nextCursor: page.nextCursor,
        clearCursor: page.nextCursor == null,
        isLoadingMore: false,
        hasLoaded: true,
      );
    } catch (error) {
      if (generation != _generation || _uid != uid || _filter != filter) {
        return;
      }
      state = state.copyWith(isLoadingMore: false, error: error);
    } finally {
      if (generation == _generation) _loadingMore = false;
    }
  }

  void applyServerData(
    TransactionPage firstPage,
    List<QueuedTransaction> queue,
  ) {
    if (_filter != TransactionFilter.all) {
      // firstPage dari sync selalu berisi semua tipe; untuk filter aktif ambil
      // halaman pertama yang sudah difilter dari server.
      unawaited(load(force: true));
      return;
    }
    _invalidate();
    _loadedUid = _uid;
    _lastFirstPage = firstPage;
    state = TransactionListState(
      items: mergeTransactionItems(firstPage.items, queue),
      nextCursor: firstPage.nextCursor,
      hasLoaded: true,
    );
  }

  void recompute(
    List<QueuedTransaction> queue, {
    OfflineSnapshot? snapshot,
  }) {
    final base = _lastFirstPage ?? snapshot?.historyFirstPage;
    if (base == null) return;
    state = state.copyWith(
      items: mergeTransactionItems(base.items, queue, filter: _filter),
      nextCursor: _lastFirstPage == null ? null : base.nextCursor,
      hasLoaded: true,
    );
  }

  void clear() {
    _invalidate();
    _loadedUid = null;
    _lastFirstPage = null;
    _filter = TransactionFilter.all;
    state = const TransactionListState();
  }
}

class TransactionMutationController extends Notifier<AsyncValue<void>> {
  @override
  AsyncValue<void> build() => const AsyncData(null);

  Future<void> _recomputeFromStore() async {
    final uid = ref.read(authGatewayProvider).currentUser?.uid;
    if (uid == null) return;
    final data = await readOfflineView(ref, uid);
    ref.read(transactionSummaryControllerProvider.notifier).recompute(
          data.queue,
          snapshot: data.snapshot,
        );
    ref.read(recentTransactionsControllerProvider.notifier).recompute(
          data.queue,
          snapshot: data.snapshot,
        );
    ref.read(transactionsListControllerProvider.notifier).recompute(
          data.queue,
          snapshot: data.snapshot,
        );
    await ref.read(statisticsControllerProvider.notifier).recomputeFromQueue();
  }

  Future<void> create({
    required TransactionType type,
    required int amount,
    required String description,
    required String date,
  }) async {
    state = const AsyncLoading<void>();
    final result = await AsyncValue.guard(() async {
      await ref.read(offlineQueueControllerProvider.notifier).create(
            type: type,
            amount: amount,
            description: description,
            date: date,
          );
      await _recomputeFromStore();
    });
    state = result;
    if (result.hasError) throw result.error!;
  }

  Future<void> update({
    required String id,
    required TransactionType type,
    required int amount,
    required String description,
    required String date,
    required String previousDate,
  }) async {
    state = const AsyncLoading<void>();
    final result = await AsyncValue.guard(() async {
      final handled = await ref.read(offlineQueueControllerProvider.notifier).update(
            id: id,
            type: type,
            amount: amount,
            description: description,
            date: date,
          );
      if (handled) {
        await _recomputeFromStore();
        return;
      }
      if (ref.read(offlineStatusProvider).isOffline) {
        throw const OfflineMutationFailure();
      }
      try {
        await ref.read(transactionsApiProvider).updateTransaction(
              id: id,
              type: type,
              amount: amount,
              description: description,
              date: date,
            );
      } on BackendFailure catch (error) {
        if (isNetworkFailure(error)) throw const OfflineMutationFailure();
        rethrow;
      }
      await _refreshAll(affectedMonths: {
        ...monthsAffectedByTransaction(previousDate),
        ...monthsAffectedByTransaction(date),
      });
    });
    state = result;
    if (result.hasError) throw result.error!;
  }

  Future<void> delete(String id, {required String previousDate}) async {
    state = const AsyncLoading<void>();
    final result = await AsyncValue.guard(() async {
      final handled =
          await ref.read(offlineQueueControllerProvider.notifier).delete(id);
      if (handled) {
        await _recomputeFromStore();
        return;
      }
      if (ref.read(offlineStatusProvider).isOffline) {
        throw const OfflineMutationFailure();
      }
      try {
        await ref.read(transactionsApiProvider).deleteTransaction(id);
      } on BackendFailure catch (error) {
        if (isNetworkFailure(error)) throw const OfflineMutationFailure();
        rethrow;
      }
      await _refreshAll(
        affectedMonths: monthsAffectedByTransaction(previousDate),
      );
    });
    state = result;
    if (result.hasError) throw result.error!;
  }

  Future<void> _refreshAll({Set<String>? affectedMonths}) async {
    await Future.wait([
      ref.read(transactionSummaryControllerProvider.notifier).refresh(),
      ref.read(recentTransactionsControllerProvider.notifier).refresh(),
      ref.read(transactionsListControllerProvider.notifier).refresh(),
    ]);
    // Mutasi server saat online: hapus cache bulan lampau terdampak, lalu
    // segarkan bulan itu + 2 bulan sesudahnya (best-effort).
    await ref.read(statisticsControllerProvider.notifier).refreshAfterSync(
          affectedMonths: affectedMonths,
        );
  }
}

/// Peta `id -> item antrean` untuk akun aktif; dipakai UI untuk badge
/// "Menunggu terkirim" / "Gagal" dan hitungan catatan gagal di Beranda.
class OfflineQueueLookupController
    extends Notifier<Map<String, QueuedTransaction>> {
  String? _loadedUid;

  @override
  Map<String, QueuedTransaction> build() {
    ref.keepAlive();
    final uid = ref.watch(authStateChangesProvider).value?.uid ??
        ref.read(authGatewayProvider).currentUser?.uid;
    ref.watch(queueRevisionProvider);
    final changed = uid != _loadedUid;
    _loadedUid = uid;
    if (uid == null) return const {};
    Future.microtask(() => _load(uid));
    return changed ? const {} : state;
  }

  Future<void> _load(String uid) async {
    final queue = await ref.read(offlineStoreProvider).readQueue(uid);
    if (uid != ref.read(authGatewayProvider).currentUser?.uid) return;
    state = {for (final item in queue) item.id: item};
  }
}

final transactionSummaryControllerProvider =
    NotifierProvider<TransactionSummaryController, AsyncValue<TransactionSummary>>(
  TransactionSummaryController.new,
);

final recentTransactionsControllerProvider =
    NotifierProvider<RecentTransactionsController, AsyncValue<List<TransactionItem>>>(
  RecentTransactionsController.new,
);

final transactionsListControllerProvider =
    NotifierProvider<TransactionsListController, TransactionListState>(
  TransactionsListController.new,
);

final transactionMutationControllerProvider =
    NotifierProvider<TransactionMutationController, AsyncValue<void>>(
  TransactionMutationController.new,
);

final offlineQueueLookupProvider =
    NotifierProvider<OfflineQueueLookupController, Map<String, QueuedTransaction>>(
  OfflineQueueLookupController.new,
);
