import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/offline/offline_providers.dart';
import '../../auth/data/auth_gateway.dart';
import '../../auth/providers/auth_providers.dart';
import '../../transactions/models/queued_transaction.dart';
import '../../transactions/providers/offline_sync_controller.dart';
import '../../transactions/providers/transactions_providers.dart';
import '../models/queued_savings.dart';
import '../models/savings_entry.dart';
import '../models/savings_entry_page.dart';
import '../models/savings_target.dart';
import '../utils/savings_format.dart';

/// ID entri/target yang sudah dihapus dari server. Dipakai untuk membersihkan
/// halaman riwayat tambahan di [SavingsViewController] tanpa menginisialisasi
/// controller tampilan dari jalur antrean.
class SavingsCacheEvictionNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => const <String>{};

  void evict(String id) => state = {...state, id};
}

final savingsCacheEvictionProvider =
    NotifierProvider<SavingsCacheEvictionNotifier, Set<String>>(
  SavingsCacheEvictionNotifier.new,
);

class SavingsQueueController extends Notifier<void> {
  @override
  void build() {}

  String? get _uid => ref.read(authGatewayProvider).currentUser?.uid;

  void _triggerSync({bool forceRefresh = false}) {
    unawaited(
      ref
          .read(offlineSyncControllerProvider.notifier)
          .sync(forceRefresh: forceRefresh)
          .catchError((Object _) {}),
    );
  }

  void _bumpQueue() => ref.read(queueRevisionProvider.notifier).bump();

  void _evictFromCache(String id) =>
      ref.read(savingsCacheEvictionProvider.notifier).evict(id);

  /// Perubahan pada data yang sudah ada di server tidak diantrekan: wajib
  /// online, dan kegagalan jaringan dilaporkan sebagai offline mutation agar
  /// UI tidak menjanjikan "perubahan disimpan di antrean".
  Future<void> _serverMutation(Future<void> Function() action) async {
    if (!await ref.read(connectivityGatewayProvider).isConnected() ||
        ref.read(offlineStatusProvider).isOffline) {
      throw const OfflineSavingsMutationFailure();
    }
    try {
      await action();
    } on BackendFailure catch (error) {
      if (isNetworkFailure(error)) throw const OfflineSavingsMutationFailure();
      rethrow;
    }
  }

  /// Membuang seluruh item antrean entri (setor/tarik/hapus entri) milik satu
  /// target. Dipakai setelah target dihapus di server atau antrean target Gagal
  /// dibuang, agar tidak ada entri yatim yang terkirim kemudian.
  Future<void> _dropQueuedEntries(String uid, String targetId) async {
    final store = ref.read(offlineStoreProvider);
    final children = await store.readSavingsQueue(
      uid,
      includePendingDelete: true,
    );
    for (final child in children) {
      if (child.targetId != targetId ||
          (child.operation != SavingsOperation.createEntry &&
              child.operation != SavingsOperation.deleteEntry)) {
        continue;
      }
      await store.removeQueuedSavings(
        uid,
        child.id,
        expectedRevision: child.revision,
      );
    }
  }

  /// Menambah target baru ke antrean tabungan. Saat online langsung dikirim
  /// oleh sinkronisasi; saat offline tetap tersimpan dengan UUID buatan client.
  Future<String> createTarget({
    required String name,
    required int targetAmount,
  }) async {
    final uid = _uid;
    if (uid == null) throw const BackendFailure(401);
    final id = const Uuid().v4();
    await ref.read(offlineStoreProvider).enqueueSavings(
          uid: uid,
          id: id,
          operation: SavingsOperation.createTarget,
          targetId: id,
          payload: <String, dynamic>{
            'name': name.trim(),
            'targetAmount': targetAmount,
          },
          now: DateTime.now(),
        );
    _bumpQueue();
    _triggerSync();
    return id;
  }

  /// Ubah nama/nominal target yang MASIH di antrean. Untuk target yang sudah
  /// ada di server, pakai [updateTarget] (PATCH langsung, tidak diantrekan).
  Future<void> updateQueuedTarget(
    String id, {
    required String name,
    required int targetAmount,
  }) async {
    final uid = _uid;
    if (uid == null) throw const BackendFailure(401);
    final store = ref.read(offlineStoreProvider);
    final item = await store.getQueuedSavings(uid, id);
    if (item == null ||
        item.isPendingDelete ||
        item.operation != SavingsOperation.createTarget) {
      throw const QueueBusyFailure();
    }
    if (item.status == QueueStatus.sending) throw const QueueBusyFailure();

    final changed = await store.updateQueuedSavings(
      uid,
      id,
      expectedRevision: item.revision,
      payload: <String, dynamic>{
        'name': name.trim(),
        'targetAmount': targetAmount,
      },
      resetToPending: item.status == QueueStatus.failed,
    );
    if (!changed) throw const QueueBusyFailure();
    _bumpQueue();
    _triggerSync();
  }

  /// Ubah nama/nominal target yang SUDAH ada di server: langsung PATCH ke API
  /// (wajib online, tidak diantrekan), lalu paksa refresh cache snapshot.
  Future<void> updateTarget(
    String id, {
    required String name,
    required int targetAmount,
  }) async {
    final uid = _uid;
    if (uid == null) throw const BackendFailure(401);
    final item = await ref.read(offlineStoreProvider).getQueuedSavings(uid, id);
    if (item != null &&
        !item.isPendingDelete &&
        item.operation == SavingsOperation.createTarget) {
      throw const QueueBusyFailure();
    }
    await _serverMutation(() => ref.read(savingsApiProvider).updateTarget(
          id,
          name: name.trim(),
          targetAmount: targetAmount,
        ));
    _bumpQueue();
    _triggerSync(forceRefresh: true);
  }

  /// Hapus target:
  /// - target di antrean → `requestDeleteSavings` (belum attempted dibuang
  ///   lokal, sudah attempted jadi `pending_delete` untuk DELETE saat online),
  ///   dan seluruh entri antrean milik target itu ikut dibuang/diantrekan hapus;
  /// - target server → langsung DELETE ke API (wajib online, tidak diantrekan).
  Future<void> deleteTarget(String id) async {
    final uid = _uid;
    if (uid == null) throw const BackendFailure(401);
    final store = ref.read(offlineStoreProvider);
    final item = await store.getQueuedSavings(uid, id);
    if (item != null &&
        !item.isPendingDelete &&
        item.operation == SavingsOperation.createTarget) {
      if (item.status == QueueStatus.sending) throw const QueueBusyFailure();
      final result = await store.requestDeleteSavings(
        uid,
        id,
        expectedRevision: item.revision,
      );
      if (result == null) throw const QueueBusyFailure();
      // Entri yang belum terkirim tak punya arti lagi setelah target dibuang:
      // createEntry yang sudah attempted tetap butuh DELETE ke server,
      // sedangkan permintaan hapus entri lain cukup dibuang lokal.
      final children = await store.readSavingsQueue(uid,
          includePendingDelete: true);
      for (final child in children) {
        if (child.targetId != id) continue;
        if (child.operation == SavingsOperation.deleteEntry) {
          await store.removeQueuedSavings(
            uid,
            child.id,
            expectedRevision: child.revision,
          );
          continue;
        }
        if (child.isPendingDelete ||
            child.operation != SavingsOperation.createEntry) {
          continue;
        }
        await store.requestDeleteSavings(
          uid,
          child.id,
          expectedRevision: child.revision,
        );
      }
      _evictFromCache(id);
      _bumpQueue();
      _triggerSync();
      return;
    }

    await _serverMutation(() => ref.read(savingsApiProvider).deleteTarget(id));
    // DELETE server meng-cascade seluruh entri target itu: buang entri antrean
    // yatim agar tidak dikirim setelah targetnya hilang.
    await _dropQueuedEntries(uid, id);
    _evictFromCache(id);
    _bumpQueue();
    _triggerSync(forceRefresh: true);
  }

  /// Mencatat setor/tarik ke antrean tabungan dengan UUID buatan client.
  Future<String> createEntry({
    required String targetId,
    required SavingsEntryType type,
    required int amount,
    required String note,
    required String date,
  }) async {
    final uid = _uid;
    if (uid == null) throw const BackendFailure(401);
    final id = const Uuid().v4();
    await ref.read(offlineStoreProvider).enqueueSavings(
          uid: uid,
          id: id,
          operation: SavingsOperation.createEntry,
          targetId: targetId,
          entryId: id,
          payload: <String, dynamic>{
            'type': type.apiValue,
            'amount': amount,
            'note': note.trim(),
            'date': date,
          },
          now: DateTime.now(),
        );
    _bumpQueue();
    _triggerSync();
    return id;
  }

  /// Hapus entri:
  /// - entri di antrean → `requestDeleteSavings` (belum attempted dibuang
  ///   lokal, sudah attempted jadi `pending_delete` untuk DELETE saat online);
  /// - entri server → langsung DELETE ke API (wajib online, tidak diantrekan).
  Future<void> deleteEntry(String id) async {
    final uid = _uid;
    if (uid == null) throw const BackendFailure(401);
    final store = ref.read(offlineStoreProvider);
    final item = await store.getQueuedSavings(uid, id);
    if (item != null &&
        !item.isPendingDelete &&
        item.operation == SavingsOperation.createEntry) {
      if (item.status == QueueStatus.sending) throw const QueueBusyFailure();
      final result = await store.requestDeleteSavings(
        uid,
        id,
        expectedRevision: item.revision,
      );
      if (result == null) throw const QueueBusyFailure();
      _evictFromCache(id);
      _bumpQueue();
      _triggerSync();
      return;
    }

    await _serverMutation(() => ref.read(savingsApiProvider).deleteEntry(id));
    _evictFromCache(id);
    _bumpQueue();
    _triggerSync(forceRefresh: true);
  }

  /// Membuang item `failed` dari antrean tanpa mengirim apa pun ke server.
  /// Entri tidak bisa diedit: pengguna menghapus lalu mencatat ulang.
  Future<void> discardFailed(String id) async {
    final uid = _uid;
    if (uid == null) throw const BackendFailure(401);
    final store = ref.read(offlineStoreProvider);
    final item = await store.getQueuedSavings(uid, id);
    if (item == null || item.status != QueueStatus.failed) return;
    await store.removeQueuedSavings(uid, id, expectedRevision: item.revision);
    if (item.operation == SavingsOperation.createTarget) {
      await _dropQueuedEntries(uid, id);
    }
    _evictFromCache(id);
    _bumpQueue();
  }
}

final savingsQueueControllerProvider =
    NotifierProvider<SavingsQueueController, void>(
  SavingsQueueController.new,
);

/// Satu target untuk ditampilkan: data server/cache + overlay antrean.
class SavingsTargetView {
  const SavingsTargetView({
    required this.id,
    required this.name,
    required this.targetAmount,
    required this.savedAmount,
    this.queueItem,
  });

  final String id;
  final String name;
  final int targetAmount;
  final int savedAmount;
  final SavingsQueueItem? queueItem;

  bool get isQueuedTarget =>
      queueItem?.operation == SavingsOperation.createTarget;

  QueueStatus? get queueStatus => queueItem?.status;
  String? get failureReason => queueItem?.failureReason;

  String? get statusBadge => switch (queueStatus) {
        QueueStatus.pending || QueueStatus.sending => 'Menunggu terkirim',
        QueueStatus.failed => 'Gagal',
        QueueStatus.pendingDelete => 'Menghapus...',
        null => null,
      };
}

/// Satu entri setor/tarik untuk ditampilkan: data server/cache + overlay antrean.
class SavingsEntryView {
  const SavingsEntryView({
    required this.id,
    required this.targetId,
    required this.type,
    required this.amount,
    required this.note,
    required this.date,
    required this.createdAt,
    this.queueItem,
  });

  final String id;
  final String targetId;
  final SavingsEntryType type;
  final int amount;
  final String note;
  final String date;
  final DateTime createdAt;
  final SavingsQueueItem? queueItem;

  String? get failureReason => queueItem?.failureReason;

  String? get statusBadge => switch (queueItem?.status) {
        QueueStatus.pending || QueueStatus.sending => 'Menunggu terkirim',
        QueueStatus.pendingDelete => 'Menghapus...',
        QueueStatus.failed => 'Gagal',
        null => null,
      };
}

class SavingsEntriesState {
  const SavingsEntriesState({
    this.items = const [],
    this.nextCursor,
    this.isLoading = false,
    this.isLoadingMore = false,
    this.error,
    this.hasLoaded = false,
    this.needsOnlineForMore = false,
  });

  final List<SavingsEntryView> items;
  final String? nextCursor;
  final bool isLoading;
  final bool isLoadingMore;
  final Object? error;
  final bool hasLoaded;
  final bool needsOnlineForMore;

  bool get hasMore => nextCursor != null;

  SavingsEntriesState copyWith({
    List<SavingsEntryView>? items,
    String? nextCursor,
    bool clearCursor = false,
    bool? isLoading,
    bool? isLoadingMore,
    Object? error,
    bool clearError = false,
    bool? hasLoaded,
    bool? needsOnlineForMore,
  }) =>
      SavingsEntriesState(
        items: items ?? this.items,
        nextCursor: clearCursor ? null : (nextCursor ?? this.nextCursor),
        isLoading: isLoading ?? this.isLoading,
        isLoadingMore: isLoadingMore ?? this.isLoadingMore,
        error: clearError ? null : (error ?? this.error),
        hasLoaded: hasLoaded ?? this.hasLoaded,
        needsOnlineForMore:
            needsOnlineForMore ?? this.needsOnlineForMore,
      );
}

class SavingsViewState {
  const SavingsViewState({
    this.targets = const [],
    this.isLoading = false,
    this.error,
    this.hasLoaded = false,
    this.entriesByTarget = const {},
  });

  final List<SavingsTargetView> targets;
  final bool isLoading;
  final Object? error;
  final bool hasLoaded;
  final Map<String, SavingsEntriesState> entriesByTarget;

  SavingsViewState copyWith({
    List<SavingsTargetView>? targets,
    bool? isLoading,
    Object? error,
    bool clearError = false,
    bool? hasLoaded,
    Map<String, SavingsEntriesState>? entriesByTarget,
  }) =>
      SavingsViewState(
        targets: targets ?? this.targets,
        isLoading: isLoading ?? this.isLoading,
        error: clearError ? null : (error ?? this.error),
        hasLoaded: hasLoaded ?? this.hasLoaded,
        entriesByTarget: entriesByTarget ?? this.entriesByTarget,
      );
}

/// Menggabungkan cache server (`OfflineSnapshot`) + antrean tabungan untuk
/// ditampilkan di layar Menabung & Detail Target, termasuk saat offline.
class SavingsViewController extends Notifier<SavingsViewState> {
  String? _loadedUid;
  int _generation = 0;
  final Map<String, List<SavingsEntry>> _extraPages = {};
  final Map<String, String?> _extraCursors = {};

  @override
  SavingsViewState build() {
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
      (_, _) => Future.microtask(() => _recompute()),
    );
    final evictionSub = ref.listen<Set<String>>(
      savingsCacheEvictionProvider,
      (_, next) {
        if (next.isEmpty) return;
        Future.microtask(() => _applyEvictions(next));
      },
    );
    ref.onDispose(() {
      authSub.close();
      queueSub.close();
      evictionSub.close();
    });
    return const SavingsViewState();
  }

  String? get _uid => ref.read(authGatewayProvider).currentUser?.uid;

  /// True selama pemuatan pertama akun ini belum selesai (data/error/offline).
  bool get isFirstLoadPending => _loadedUid == null && _uid != null;

  /// Mengeluarkan entri/target yang sudah dihapus dari halaman riwayat tambahan
  /// yang di-cache di memori.
  Future<void> _applyEvictions(Set<String> ids) async {
    var changed = false;
    for (final id in ids) {
      if (_extraPages.remove(id) != null) changed = true;
      if (_extraCursors.remove(id) != null) changed = true;
      for (final page in _extraPages.entries.toList()) {
        final remaining = page.value.where((e) => e.id != id).toList();
        if (remaining.length != page.value.length) {
          _extraPages[page.key] = remaining;
          changed = true;
        }
      }
    }
    if (changed) await _recompute();
  }

  Future<void> _handleAuthChanged(String? uid) async {
    _generation++;
    _loadedUid = null;
    _extraPages.clear();
    _extraCursors.clear();
    state = const SavingsViewState();
    if (uid != null) await load();
  }

  Future<List<SavingsQueueItem>> _readSavingsQueue(String uid) =>
      ref.read(offlineStoreProvider).readSavingsQueue(
            uid,
            includePendingDelete: true,
          );

  Future<void> load({bool force = false}) async {
    final uid = _uid;
    if (uid == null) {
      _generation++;
      _loadedUid = null;
      _extraPages.clear();
      _extraCursors.clear();
      state = const SavingsViewState();
      return;
    }
    if (!force && _loadedUid == uid && state.hasLoaded) return;
    final generation = ++_generation;
    if (force) {
      _extraPages.clear();
      _extraCursors.clear();
    }
    state = state.copyWith(isLoading: true, clearError: true);

    final data = await readOfflineView(ref, uid);
    if (generation != _generation || _uid != uid) return;
    final needFetch = force ||
        data.snapshot?.savingsTargets == null ||
        (data.snapshot?.savingsEntryFirstPages?.isEmpty ?? true) &&
            (data.snapshot?.savingsTargets?.isNotEmpty ?? false);
    if (needFetch &&
        await ref.read(connectivityGatewayProvider).isConnected()) {
      try {
        final api = ref.read(savingsApiProvider);
        final targets = await api.getTargets();
        if (generation != _generation || _uid != uid) return;
        final pages = <String, SavingsEntryPage>{};
        await Future.wait(targets.map((target) async {
          try {
            pages[target.id] = await api.listEntries(
              target.id,
              limit: kTransactionsPageLimit,
            );
          } on BackendFailure catch (e) {
            if (e.statusCode == 404) return;
            rethrow;
          }
        }));
        if (generation != _generation || _uid != uid) return;
        await saveSnapshotPart(
          ref,
          uid,
          savingsTargets: targets,
          savingsEntryFirstPages: pages,
        );
      } on BackendFailure catch (e) {
        if (generation != _generation || _uid != uid) return;
        if (data.snapshot?.savingsTargets == null) {
          state = state.copyWith(error: e, isLoading: false);
          return;
        }
      }
    }
    if (generation != _generation || _uid != uid) return;
    _loadedUid = uid;
    await _recompute(generation: generation);
  }

  Future<void> _recompute({int? generation}) async {
    final uid = _uid;
    if (uid == null) return;
    final gen = generation ?? _generation;
    final data = await readOfflineView(ref, uid);
    final savingsQueue = await _readSavingsQueue(uid);
    if (gen != _generation || _uid != uid) return;

    final targets = _buildTargets(
      data.snapshot?.savingsTargets ?? const <SavingsTarget>[],
      savingsQueue,
    );
    final entriesByTarget = <String, SavingsEntriesState>{};
    for (final target in targets) {
      entriesByTarget[target.id] = _buildEntriesState(
        target.id,
        data.snapshot?.savingsEntryFirstPages?[target.id],
        savingsQueue,
        previous: state.entriesByTarget[target.id],
      );
    }
    state = state.copyWith(
      targets: targets,
      entriesByTarget: entriesByTarget,
      isLoading: false,
      hasLoaded: true,
    );
  }

  List<SavingsTargetView> _buildTargets(
    List<SavingsTarget> serverTargets,
    List<SavingsQueueItem> savingsQueue,
  ) {
    final queuedTargets = savingsQueue
        .where((item) =>
            item.operation == SavingsOperation.createTarget &&
            !item.isPendingDelete)
        .toList()
      ..sort((a, b) => b.seq.compareTo(a.seq));
    final queuedIds = queuedTargets.map((e) => e.id).toSet();
    final deletingIds = savingsQueue
        .where((item) =>
            item.operation == SavingsOperation.createTarget &&
            item.isPendingDelete)
        .map((e) => e.id)
        .toSet();

    return [
      for (final item in queuedTargets)
        SavingsTargetView(
          id: item.id,
          name: item.name,
          targetAmount: item.targetAmount,
          savedAmount: effectiveSavedAmount(0, item.id, savingsQueue),
          queueItem: item,
        ),
      for (final target in serverTargets)
        if (!queuedIds.contains(target.id) && !deletingIds.contains(target.id))
          SavingsTargetView(
            id: target.id,
            name: target.name,
            targetAmount: target.targetAmount,
            savedAmount: effectiveSavedAmount(
              target.savedAmount,
              target.id,
              savingsQueue,
            ),
          ),
    ];
  }

  SavingsEntriesState _buildEntriesState(
    String targetId,
    SavingsEntryPage? cachedPage,
    List<SavingsQueueItem> savingsQueue,
    {SavingsEntriesState? previous,
  }) {
    final serverItems = <String, SavingsEntry>{
      for (final entry in cachedPage?.items ?? const <SavingsEntry>[])
        entry.id: entry,
      for (final entry in _extraPages[targetId] ?? const <SavingsEntry>[])
        entry.id: entry,
    }.values.toList();
    final serverIds = serverItems.map((e) => e.id).toSet();
    final queuedEntries = savingsQueue.where((item) =>
        item.operation == SavingsOperation.createEntry &&
        item.targetId == targetId &&
        !serverIds.contains(item.id));
    final views = <SavingsEntryView>[
      for (final entry in serverItems)
        SavingsEntryView(
          id: entry.id,
          targetId: entry.targetId,
          type: entry.type,
          amount: entry.amount,
          note: entry.note,
          date: entry.date,
          createdAt: entry.createdAt,
        ),
      for (final item in queuedEntries)
        SavingsEntryView(
          id: item.id,
          targetId: item.targetId,
          type: SavingsEntryType.fromApi(item.type),
          amount: item.amount,
          note: item.note,
          date: item.date,
          createdAt: item.createdAt,
          queueItem: item,
        ),
    ];
    views.sort((a, b) {
      final dateCmp = b.date.compareTo(a.date);
      if (dateCmp != 0) return dateCmp;
      final createdCmp = b.createdAt.compareTo(a.createdAt);
      if (createdCmp != 0) return createdCmp;
      return b.id.compareTo(a.id);
    });
    final nextCursor = _extraCursors.containsKey(targetId)
        ? _extraCursors[targetId]
        : cachedPage?.nextCursor;
    return SavingsEntriesState(
      items: views,
      nextCursor: nextCursor,
      isLoading: previous?.isLoading ?? false,
      isLoadingMore: previous?.isLoadingMore ?? false,
      error: previous?.error,
      hasLoaded: cachedPage != null || previous?.hasLoaded == true,
      needsOnlineForMore: previous?.needsOnlineForMore ?? false,
    );
  }

  Future<void> loadEntries(String targetId, {bool force = false}) async {
    final uid = _uid;
    if (uid == null) return;
    final generation = _generation;
    final data = await readOfflineView(ref, uid);
    if (generation != _generation || _uid != uid) return;
    if (state.targets.any((t) => t.id == targetId && t.isQueuedTarget)) {
      // Target belum ada di server → riwayat hanya berasal dari antrean lokal.
      _patchEntries(targetId, (s) => s.copyWith(hasLoaded: true));
      return;
    }
    if (!force && data.snapshot?.savingsEntryFirstPages?[targetId] != null) {
      await _recompute(generation: generation);
      return;
    }
    if (force) {
      _extraPages.remove(targetId);
      _extraCursors.remove(targetId);
    }
    if (!await ref.read(connectivityGatewayProvider).isConnected()) {
      _patchEntries(targetId, (s) => s.copyWith(
            hasLoaded: true,
            needsOnlineForMore: true,
          ));
      return;
    }
    _patchEntries(targetId, (s) => s.copyWith(isLoading: true, clearError: true));
    try {
      final page = await ref
          .read(savingsApiProvider)
          .listEntries(targetId, limit: kTransactionsPageLimit);
      if (generation != _generation || _uid != uid) return;
      await saveSnapshotPart(
        ref,
        uid,
        savingsEntryFirstPages: {targetId: page},
      );
      await _recompute(generation: generation);
    } on BackendFailure catch (e) {
      if (generation != _generation || _uid != uid) return;
      _patchEntries(targetId, (s) => s.copyWith(error: e, isLoading: false));
    }
  }

  Future<void> loadMoreEntries(String targetId) async {
    final uid = _uid;
    if (uid == null) return;
    final current = state.entriesByTarget[targetId];
    if (current == null || !current.hasMore || current.isLoadingMore) return;
    if (!await ref.read(connectivityGatewayProvider).isConnected()) {
      _patchEntries(targetId, (s) => s.copyWith(needsOnlineForMore: true));
      return;
    }
    final generation = _generation;
    _patchEntries(targetId, (s) => s.copyWith(
          isLoadingMore: true,
          clearError: true,
          needsOnlineForMore: false,
        ));
    try {
      final page = await ref
          .read(savingsApiProvider)
          .listEntries(targetId, cursor: current.nextCursor);
      if (generation != _generation || _uid != uid) return;
      _extraPages[targetId] = [
        ...?_extraPages[targetId],
        ...page.items,
      ];
      _extraCursors[targetId] = page.nextCursor;
      await _recompute(generation: generation);
    } on BackendFailure catch (e) {
      if (generation != _generation || _uid != uid) return;
      _patchEntries(targetId, (s) => s.copyWith(
            error: e,
            isLoadingMore: false,
            needsOnlineForMore: isNetworkFailure(e),
          ));
    }
  }

  void _patchEntries(
    String targetId,
    SavingsEntriesState Function(SavingsEntriesState) update,
  ) {
    final current = state.entriesByTarget[targetId];
    if (current == null) return;
    state = state.copyWith(
      entriesByTarget: {
        ...state.entriesByTarget,
        targetId: update(current),
      },
    );
  }
}

final savingsViewControllerProvider =
    NotifierProvider<SavingsViewController, SavingsViewState>(
  SavingsViewController.new,
);
