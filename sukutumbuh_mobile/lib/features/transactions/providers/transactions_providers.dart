import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/data/auth_gateway.dart';
import '../../auth/providers/auth_providers.dart';
import '../data/transactions_api.dart';
import '../models/transaction.dart';
import '../models/transaction_summary.dart';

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
  bool _loading = false;
  int _generation = 0;

  @override
  AsyncValue<TransactionSummary> build() {
    ref.listen<AsyncValue<AppAuthUser?>>(
      authStateChangesProvider,
      (previous, next) {
        final uid = next.value?.uid;
        if (previous?.value?.uid == uid && _loadedUid == uid) return;
        Future.microtask(() => _handleAuthChanged(uid));
      },
    );
    return const AsyncData<TransactionSummary>(TransactionSummary.zero);
  }

  String? get _uid => ref.read(authGatewayProvider).currentUser?.uid;

  Future<void> _handleAuthChanged(String? uid) async {
    _generation++;
    _loading = false;
    _loadedUid = null;
    state = const AsyncData<TransactionSummary>(TransactionSummary.zero);
    if (uid == null || ref.read(registrationInProgressProvider)) return;
    await load(force: true);
  }

  Future<void> load({bool force = false}) async {
    final uid = _uid;
    if (uid == null) {
      _generation++;
      _loading = false;
      _loadedUid = null;
      state = const AsyncData<TransactionSummary>(TransactionSummary.zero);
      return;
    }
    if (!force && _loadedUid == uid && state.hasValue) return;
    if (_loading && !force) return;
    final generation = ++_generation;
    _loading = true;
    state = const AsyncLoading<TransactionSummary>();
    try {
      final summary = await ref.read(transactionsApiProvider).getSummary();
      if (generation != _generation || _uid != uid) return;
      _loadedUid = uid;
      state = AsyncData<TransactionSummary>(summary);
    } catch (error, stackTrace) {
      if (generation != _generation || _uid != uid) return;
      state = AsyncError<TransactionSummary>(error, stackTrace);
    } finally {
      if (generation == _generation) _loading = false;
    }
  }

  Future<void> refresh() => load(force: true);

  void clear() {
    _generation++;
    _loading = false;
    _loadedUid = null;
    state = const AsyncData<TransactionSummary>(TransactionSummary.zero);
  }
}

class RecentTransactionsController extends Notifier<AsyncValue<List<TransactionItem>>> {
  String? _loadedUid;
  bool _loading = false;
  int _generation = 0;

  @override
  AsyncValue<List<TransactionItem>> build() {
    ref.listen<AsyncValue<AppAuthUser?>>(
      authStateChangesProvider,
      (previous, next) {
        final uid = next.value?.uid;
        if (previous?.value?.uid == uid && _loadedUid == uid) return;
        Future.microtask(() => _handleAuthChanged(uid));
      },
    );
    return const AsyncData<List<TransactionItem>>(<TransactionItem>[]);
  }

  String? get _uid => ref.read(authGatewayProvider).currentUser?.uid;

  Future<void> _handleAuthChanged(String? uid) async {
    _generation++;
    _loading = false;
    _loadedUid = null;
    state = const AsyncData<List<TransactionItem>>(<TransactionItem>[]);
    if (uid == null || ref.read(registrationInProgressProvider)) return;
    await load(force: true);
  }

  Future<void> load({bool force = false}) async {
    final uid = _uid;
    if (uid == null) {
      _generation++;
      _loading = false;
      _loadedUid = null;
      state = const AsyncData<List<TransactionItem>>(<TransactionItem>[]);
      return;
    }
    if (!force && _loadedUid == uid && state.hasValue) return;
    if (_loading && !force) return;
    final generation = ++_generation;
    _loading = true;
    state = const AsyncLoading<List<TransactionItem>>();
    try {
      final page = await ref
          .read(transactionsApiProvider)
          .listTransactions(limit: kRecentTransactionsLimit);
      if (generation != _generation || _uid != uid) return;
      _loadedUid = uid;
      state = AsyncData<List<TransactionItem>>(page.items);
    } catch (error, stackTrace) {
      if (generation != _generation || _uid != uid) return;
      state = AsyncError<List<TransactionItem>>(error, stackTrace);
    } finally {
      if (generation == _generation) _loading = false;
    }
  }

  Future<void> refresh() => load(force: true);

  void clear() {
    _generation++;
    _loading = false;
    _loadedUid = null;
    state = const AsyncData<List<TransactionItem>>(<TransactionItem>[]);
  }
}

class TransactionsListController extends Notifier<TransactionListState> {
  String? _loadedUid;
  TransactionFilter _filter = TransactionFilter.all;
  bool _loading = false;
  bool _loadingMore = false;
  int _generation = 0;

  TransactionFilter get filter => _filter;

  @override
  TransactionListState build() {
    ref.listen<AsyncValue<AppAuthUser?>>(
      authStateChangesProvider,
      (previous, next) {
        final uid = next.value?.uid;
        if (previous?.value?.uid == uid && _loadedUid == uid) return;
        Future.microtask(() => _handleAuthChanged(uid));
      },
    );
    return const TransactionListState();
  }

  String? get _uid => ref.read(authGatewayProvider).currentUser?.uid;
  TransactionsApi get _api => ref.read(transactionsApiProvider);

  void _invalidate() {
    _generation++;
    _loading = false;
    _loadingMore = false;
  }

  Future<void> _handleAuthChanged(String? uid) async {
    _invalidate();
    _loadedUid = null;
    _filter = TransactionFilter.all;
    state = const TransactionListState();
    if (uid == null || ref.read(registrationInProgressProvider)) return;
    await load(force: true);
  }

  Future<void> load({bool force = false}) async {
    final uid = _uid;
    if (uid == null) {
      _invalidate();
      _loadedUid = null;
      state = const TransactionListState();
      return;
    }
    if (!force && _loadedUid == uid && state.hasLoaded) return;
    if (_loading && !force) return;
    final generation = ++_generation;
    _loading = true;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final page = await _api.listTransactions(
        type: _filter.type,
        limit: kTransactionsPageLimit,
      );
      if (generation != _generation || _uid != uid) return;
      _loadedUid = uid;
      state = TransactionListState(
        items: page.items,
        nextCursor: page.nextCursor,
        isLoading: false,
        isLoadingMore: false,
        hasLoaded: true,
      );
    } catch (error) {
      if (generation != _generation || _uid != uid) return;
      state = state.copyWith(
        isLoading: false,
        error: error,
        hasLoaded: true,
      );
    } finally {
      if (generation == _generation) _loading = false;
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
    await load(force: true);
  }

  Future<void> loadMore() async {
    final uid = _uid;
    if (uid == null) return;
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

  void clear() {
    _invalidate();
    _loadedUid = null;
    _filter = TransactionFilter.all;
    state = const TransactionListState();
  }
}

class TransactionMutationController extends Notifier<AsyncValue<void>> {
  @override
  AsyncValue<void> build() => const AsyncData(null);

  Future<void> create({
    required TransactionType type,
    required int amount,
    required String description,
    required String date,
  }) async {
    state = const AsyncLoading<void>();
    final result = await AsyncValue.guard(() async {
      await ref.read(transactionsApiProvider).createTransaction(
            type: type,
            amount: amount,
            description: description,
            date: date,
          );
      await _refreshAll();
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
  }) async {
    state = const AsyncLoading<void>();
    final result = await AsyncValue.guard(() async {
      await ref.read(transactionsApiProvider).updateTransaction(
            id: id,
            type: type,
            amount: amount,
            description: description,
            date: date,
          );
      await _refreshAll();
    });
    state = result;
    if (result.hasError) throw result.error!;
  }

  Future<void> delete(String id) async {
    state = const AsyncLoading<void>();
    final result = await AsyncValue.guard(() async {
      await ref.read(transactionsApiProvider).deleteTransaction(id);
      await _refreshAll();
    });
    state = result;
    if (result.hasError) throw result.error!;
  }

  Future<void> _refreshAll() async {
    await Future.wait([
      ref.read(transactionSummaryControllerProvider.notifier).refresh(),
      ref.read(recentTransactionsControllerProvider.notifier).refresh(),
      ref.read(transactionsListControllerProvider.notifier).refresh(),
    ]);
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
