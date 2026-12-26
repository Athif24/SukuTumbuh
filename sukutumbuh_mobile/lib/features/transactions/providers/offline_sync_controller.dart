import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/offline/offline_providers.dart';
import '../../auth/data/auth_gateway.dart';
import '../../auth/providers/auth_providers.dart';
import '../models/offline_snapshot.dart';
import '../models/queued_transaction.dart';
import '../models/transaction.dart';
import '../models/transaction_page.dart';
import '../models/transaction_summary.dart';
import 'transactions_providers.dart';

class OfflineSyncController extends Notifier<void> {
  Object? _runToken;
  bool _resyncRequested = false;
  int _generation = 0;
  String? _activeUid;
  bool _staleResetDone = false;

  @override
  void build() {
    // Sinkronisasi harus tetap aktif meski tidak ada widget yang men-watch-nya.
    ref.keepAlive();
    final subscription =
        ref.read(connectivityGatewayProvider).onConnectedChanged.listen((
      connected,
    ) {
      if (!connected) {
        ref.read(offlineStatusProvider.notifier).reportOffline();
      } else {
        Future.microtask(() => sync());
      }
    });
    final authSub = ref.listen<AsyncValue<AppAuthUser?>>(
      authStateChangesProvider,
      (previous, next) {
        final uid = next.value?.uid;
        if (uid != null && uid != previous?.value?.uid) {
          // Kirim antrean akun yang baru masuk (mis. setelah Keluar lalu masuk lagi).
          Future.microtask(() => sync());
        }
      },
    );
    ref.onDispose(() {
      subscription.cancel();
      authSub.close();
    });
  }

  bool _isCurrent(String uid, int generation) =>
      generation == _generation &&
      ref.read(authGatewayProvider).currentUser?.uid == uid;

  /// Membatalkan sinkronisasi yang sedang berjalan untuk akun aktif
  /// (dipanggil sebelum Keluar / Hapus Akun).
  void cancelForCurrentUser() {
    _generation++;
    _activeUid = null;
    _resyncRequested = false;
    _runToken = null;
  }

  /// Dipanggil saat app dibuka / resumed / koneksi pulih.
  /// Tidak melakukan request bila antrean & penghapusan tertunda kosong,
  /// kecuali `forceRefresh: true` (pull-to-refresh).
  Future<void> sync({bool forceRefresh = false}) async {
    final uid = ref.read(authGatewayProvider).currentUser?.uid;
    if (uid == null) return;
    if (_activeUid != uid || _runToken == null) {
      _activeUid = uid;
      _generation++;
      _staleResetDone = false;
    }
    if (forceRefresh) _resyncRequested = true;
    if (_runToken != null) {
      _resyncRequested = true;
      return;
    }

    final token = Object();
    _runToken = token;
    final generation = _generation;
    try {
      do {
        _resyncRequested = false;
        await _runOnce(uid, generation, forceRefresh: forceRefresh);
        forceRefresh = false;
      } while (_resyncRequested && _isCurrent(uid, generation));
    } finally {
      if (identical(_runToken, token)) {
        _runToken = null;
        _resyncRequested = false;
      }
    }
  }

  Future<void> _runOnce(
    String uid,
    int generation, {
    required bool forceRefresh,
  }) async {
    final store = ref.read(offlineStoreProvider);
    final api = ref.read(transactionsApiProvider);

    if (!await ref.read(connectivityGatewayProvider).isConnected()) {
      ref.read(offlineStatusProvider.notifier).reportOffline();
      return;
    }
    if (!_isCurrent(uid, generation)) return;

    if (!_staleResetDone) {
      await store.resetStaleSending(uid);
      _staleResetDone = true;
    }
    final queue = await store.readQueue(uid);
    final pendingDeletes = await store.readPendingDelete(uid);
    if (queue.isEmpty && pendingDeletes.isEmpty && !forceRefresh) return;
    if (!_isCurrent(uid, generation)) return;

    final confirmed = <({String id, int revision})>[];
    var hadError = false;
    var offline = false;

    for (final item in queue) {
      if (!_isCurrent(uid, generation)) return;
      if (item.status == QueueStatus.failed ||
          item.status == QueueStatus.pendingDelete) {
        continue;
      }
      if (item.serverConfirmed) {
        // POST sudah sukses sebelumnya, hanya snapshot yang gagal; cukup
        // tampung untuk dihapus bersama snapshot baru (tanpa POST ulang).
        confirmed.add((id: item.id, revision: item.revision));
        continue;
      }

      final revision = await store.markSending(
        uid,
        item.id,
        expectedRevision: item.revision,
      );
      if (revision == null) continue;
      final inFlight = item.copyWith(
        status: QueueStatus.sending,
        attempted: true,
        revision: revision,
      );
      _bumpQueue();

      try {
        final serverItem = await api.createTransaction(
          id: inFlight.id,
          type: inFlight.type,
          amount: inFlight.amount,
          description: inFlight.description,
          date: inFlight.date,
        );
        if (!_isCurrent(uid, generation)) return;

        // Respons 200 dengan isi berbeda: catatan sudah tersimpan di server
        // dari percobaan pertama, lalu pengguna mengubahnya secara lokal.
        // Jangan buang perubahan pengguna — kirim PATCH dengan isi lokal.
        if (!sameTransactionContent(serverItem, inFlight)) {
          await api.updateTransaction(
            id: inFlight.id,
            type: inFlight.type,
            amount: inFlight.amount,
            description: inFlight.description,
            date: inFlight.date,
          );
          if (!_isCurrent(uid, generation)) return;
        }
        confirmed.add((id: inFlight.id, revision: revision));
      } on BackendFailure catch (e) {
        if (!_isCurrent(uid, generation)) return;
        if (e.statusCode == 400 || e.statusCode == 409) {
          await store.markFailed(
            uid,
            inFlight.id,
            expectedRevision: revision,
            kind: e.statusCode == 409
                ? QueueFailureKind.conflict
                : QueueFailureKind.badRequest,
            reason: e.statusCode == 409 ? 'Conflict' : 'Bad Request',
          );
          _bumpQueue();
          continue;
        }
        await store.markPending(uid, inFlight.id, expectedRevision: revision);
        _bumpQueue();
        hadError = true;
        if (e.statusCode == null) offline = true;
        break;
      }
    }

    for (final item in pendingDeletes) {
      if (!_isCurrent(uid, generation)) return;
      try {
        await api.deleteTransaction(item.id);
        if (!_isCurrent(uid, generation)) return;
        confirmed.add((id: item.id, revision: item.revision));
      } on BackendFailure catch (e) {
        if (!_isCurrent(uid, generation)) return;
        if (e.statusCode == 404) {
          // Sudah terhapus di server / belum pernah tersimpan → sukses.
          confirmed.add((id: item.id, revision: item.revision));
          continue;
        }
        hadError = true;
        if (e.statusCode == null) offline = true;
        break;
      }
    }

    if (offline) {
      ref.read(offlineStatusProvider.notifier).reportOffline();
    }

    final needSnapshot = confirmed.isNotEmpty || forceRefresh;
    if (!needSnapshot) return;

    OfflineSnapshot? snapshot;
    if (!offline) {
      try {
        final results = await Future.wait([
          api.getSummary(),
          api.listTransactions(limit: kRecentTransactionsLimit),
          api.listTransactions(limit: kTransactionsPageLimit),
        ]);
        if (!_isCurrent(uid, generation)) return;
        final recentPage = results[1] as TransactionPage;
        final historyPage = results[2] as TransactionPage;
        snapshot = OfflineSnapshot(
          summary: results[0] as TransactionSummary,
          recent: recentPage.items,
          historyFirstPage: historyPage,
          cachedAt: DateTime.now(),
        );
      } on BackendFailure catch (e) {
        if (!_isCurrent(uid, generation)) return;
        hadError = true;
        if (e.statusCode == null) {
          offline = true;
          ref.read(offlineStatusProvider.notifier).reportOffline();
        }
      }
    }

    if (!_isCurrent(uid, generation)) return;
    final freshSnapshot = snapshot;
    if (freshSnapshot == null) {
      // POST sudah sukses, tetapi snapshot gagal diambil. Kembalikan baris ke
      // `pending` (attempted tetap true) dan tandai serverConfirmed agar tidak
      // tertinggal `sending` maupun dihitung dua kali saat ringkasan dimuat ulang.
      for (final entry in confirmed) {
        await store.markServerConfirmed(
          uid,
          entry.id,
          expectedRevision: entry.revision,
        );
      }
      _bumpQueue();
      return;
    }

    // Konfirmasi antrean dan snapshot baru ditulis dalam satu transaksi DB.
    await store.transaction((txn) async {
      for (final entry in confirmed) {
        await txn.removeQueued(uid, entry.id, expectedRevision: entry.revision);
      }
      await txn.saveSnapshot(uid, freshSnapshot);
    });
    if (!_isCurrent(uid, generation)) return;
    _bumpQueue();
    final remainingQueue = await store.readQueue(uid);
    ref.read(offlineStatusProvider.notifier).reportOnline(
          syncedAt: freshSnapshot.cachedAt,
          cachedAt: freshSnapshot.cachedAt,
        );
    _applySnapshotToControllers(freshSnapshot, remainingQueue);
    if (!hadError && !offline) {
      _resyncRequested = true;
    }
  }

  void _applySnapshotToControllers(
    OfflineSnapshot snapshot,
    List<QueuedTransaction> queue,
  ) {
    ref.read(transactionSummaryControllerProvider.notifier).applyServerData(
          snapshot.summary!,
          queue,
        );
    ref.read(recentTransactionsControllerProvider.notifier).applyServerData(
          snapshot.recent!,
          queue,
        );
    ref.read(transactionsListControllerProvider.notifier).applyServerData(
          snapshot.historyFirstPage!,
          queue,
        );
  }

  void _bumpQueue() {
    ref.read(queueRevisionProvider.notifier).bump();
  }
}

/// Operasi antrean lokal yang dipakai [TransactionMutationController].
/// Menulis ke `OfflineStore` **sebelum** sinkronisasi agar tahan saat aplikasi
/// ditutup di tengah pengiriman.
class OfflineQueueController extends Notifier<void> {
  @override
  void build() {}

  String? get _uid => ref.read(authGatewayProvider).currentUser?.uid;

  /// Sinkronisasi berjalan di belakang: operasi lokal selesai begitu tersimpan
  /// di SQLite, tanpa menunggu jaringan. Error sinkronisasi ditangani di dalam
  /// [OfflineSyncController] dan tidak boleh menggagalkan mutasi lokal.
  void _triggerSync() {
    unawaited(
      ref.read(offlineSyncControllerProvider.notifier).sync().catchError((
        Object _,
      ) {}),
    );
  }

  Future<void> create({
    required TransactionType type,
    required int amount,
    required String description,
    required String date,
  }) async {
    final uid = _uid;
    if (uid == null) throw const BackendFailure(401);
    final id = const Uuid().v4();
    final now = DateTime.now();
    await ref.read(offlineStoreProvider).enqueue(
          uid: uid,
          id: id,
          type: type,
          amount: amount,
          description: description,
          date: date,
          now: now,
        );
    ref.read(queueRevisionProvider.notifier).bump();
    _triggerSync();
  }

  /// Mengembalikan `true` bila `id` ada di antrean akun aktif dan ditangani
  /// secara lokal. Item gagal 409 otomatis diberi UUID baru.
  Future<bool> update({
    required String id,
    required TransactionType type,
    required int amount,
    required String description,
    required String date,
  }) async {
    final uid = _uid;
    if (uid == null) throw const BackendFailure(401);
    final store = ref.read(offlineStoreProvider);
    final item = await store.getQueued(uid, id);
    if (item == null || item.isPendingDelete) return false;
    if (item.status == QueueStatus.sending) throw const QueueBusyFailure();

    final isConflict =
        item.status == QueueStatus.failed &&
            item.failureKind == QueueFailureKind.conflict;
    final newId = isConflict ? const Uuid().v4() : null;
    final changed = await store.updateQueued(
      uid,
      id,
      expectedRevision: item.revision,
      type: type,
      amount: amount,
      description: description,
      date: date,
      newId: newId,
      resetToPending: item.status == QueueStatus.failed,
      clearAttempted: isConflict,
      clearServerConfirmed: item.serverConfirmed,
    );
    if (!changed) throw const QueueBusyFailure();
    ref.read(queueRevisionProvider.notifier).bump();
    _triggerSync();
    return true;
  }

  /// Mengembalikan `true` bila `id` ada di antrean akun aktif.
  /// Item yang sudah pernah dicoba kirim menjadi `pending_delete`, bukan
  /// langsung dibuang, agar server ikut dihapus saat online.
  Future<bool> delete(String id) async {
    final uid = _uid;
    if (uid == null) throw const BackendFailure(401);
    final store = ref.read(offlineStoreProvider);
    final item = await store.getQueued(uid, id);
    if (item == null || item.isPendingDelete) return false;
    if (item.status == QueueStatus.sending) throw const QueueBusyFailure();

    final result = await store.requestDelete(
      uid,
      id,
      expectedRevision: item.revision,
    );
    if (result == null) throw const QueueBusyFailure();
    ref.read(queueRevisionProvider.notifier).bump();
    _triggerSync();
    return true;
  }
}

final offlineSyncControllerProvider =
    NotifierProvider<OfflineSyncController, void>(
  OfflineSyncController.new,
);

final offlineQueueControllerProvider =
    NotifierProvider<OfflineQueueController, void>(
  OfflineQueueController.new,
);
