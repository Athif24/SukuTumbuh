import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/offline/offline_providers.dart';
import '../../auth/data/auth_gateway.dart';
import '../../auth/providers/auth_providers.dart';
import '../../savings/models/queued_savings.dart';
import '../../savings/models/savings_entry.dart';
import '../../savings/models/savings_entry_page.dart';
import '../../savings/models/savings_target.dart';
import '../../savings/utils/savings_format.dart';
import '../../statistics/providers/statistics_providers.dart';
import '../../statistics/utils/statistics_calculator.dart';
import '../models/offline_snapshot.dart';
import '../models/queued_transaction.dart';
import '../models/transaction.dart';
import '../models/transaction_page.dart';
import '../models/transaction_summary.dart';
import 'transactions_providers.dart';

class OfflineSyncController extends Notifier<void> {
  Object? _runToken;
  bool _resyncRequested = false;
  bool _pendingForceRefresh = false;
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
      ref.mounted &&
      generation == _generation &&
      ref.read(authGatewayProvider).currentUser?.uid == uid;

  /// `true` saat antrean sedang dikirim; prefetch tidak boleh jalan bersamaan.
  bool get isSyncing => _runToken != null;

  /// Membatalkan sinkronisasi yang sedang berjalan untuk akun aktif
  /// (dipanggil sebelum Keluar / Hapus Akun).
  void cancelForCurrentUser() {
    _generation++;
    _activeUid = null;
    _resyncRequested = false;
    _pendingForceRefresh = false;
    _runToken = null;
  }

  /// Dipanggil saat app dibuka / resumed / koneksi pulih.
  /// Tidak melakukan request bila antrean & penghapusan tertunda kosong,
  /// kecuali `forceRefresh: true` (pull-to-refresh) atau status masih offline
  /// (banner "Offline, data terakhir" perlu dikonfirmasi ke server).
  Future<void> sync({bool forceRefresh = false}) async {
    final uid = ref.read(authGatewayProvider).currentUser?.uid;
    if (uid == null) return;
    if (_activeUid != uid || _runToken == null) {
      _activeUid = uid;
      _generation++;
      _staleResetDone = false;
    }
    if (forceRefresh) {
      _resyncRequested = true;
      _pendingForceRefresh = true;
    }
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
        final runForce = forceRefresh || _pendingForceRefresh;
        _pendingForceRefresh = false;
        await _runOnce(uid, generation, forceRefresh: runForce);
        forceRefresh = false;
      } while (_resyncRequested && _isCurrent(uid, generation));
    } finally {
      if (identical(_runToken, token)) {
        _runToken = null;
        _resyncRequested = false;
        _pendingForceRefresh = false;
        // Prefetch hanya setelah seluruh siklus sync selesai (termasuk jalur
        // antrean kosong), tidak saat antrean sedang dikirim.
        if (_isCurrent(uid, generation)) {
          ref.read(statisticsControllerProvider.notifier).ensureBackgroundPrefetch();
        }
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
    final savingsApi = ref.read(savingsApiProvider);

    if (!await ref.read(connectivityGatewayProvider).isConnected()) {
      ref.read(offlineStatusProvider.notifier).reportOffline();
      return;
    }
    if (!_isCurrent(uid, generation)) return;

    // Banner "Offline, data terakhir" hanya boleh hilang bila request ke
    // server benar-benar berhasil. Selama status masih offline, perlakukan
    // sinkronisasi ini sebagai forceRefresh walau antrean kosong.
    final effectiveForce =
        forceRefresh || ref.read(offlineStatusProvider).isOffline;

    if (!_staleResetDone) {
      await store.resetStaleSending(uid);
      await store.resetStaleSavingsSending(uid);
      _staleResetDone = true;
    }
    final queue = await store.readQueue(uid);
    final pendingDeletes = await store.readPendingDelete(uid);
    final savingsQueue = await store.readSavingsQueue(uid);
    final savingsPendingDeletes = await store.readSavingsPendingDelete(uid);
    if (queue.isEmpty &&
        pendingDeletes.isEmpty &&
        savingsQueue.isEmpty &&
        savingsPendingDeletes.isEmpty &&
        !effectiveForce) {
      return;
    }
    if (!_isCurrent(uid, generation)) return;

    final confirmed = <({String id, int revision})>[];
    final confirmedSavings = <({String id, int revision})>[];
    final affectedMonths = <String>{};
    var hadError = false;
    var offline = false;
    var savingsRefreshRequested = false;
    var waitingForQueuedTarget = false;
    var sentTargetThisRun = false;

    for (final item in queue) {
      if (!_isCurrent(uid, generation)) return;
      if (item.status == QueueStatus.failed ||
          item.status == QueueStatus.pendingDelete) {
        continue;
      }
      if (item.serverConfirmed) {
        // POST sudah sukses sebelumnya, hanya snapshot yang gagal; cukup
        // tampung untuk dihapus bersama snapshot baru (tanpa POST ulang).
        affectedMonths.addAll(monthsAffectedByTransaction(item.date));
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
          affectedMonths.addAll(monthsAffectedByTransaction(serverItem.date));
        }
        affectedMonths.addAll(monthsAffectedByTransaction(inFlight.date));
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
        affectedMonths.addAll(monthsAffectedByTransaction(item.date));
        confirmed.add((id: item.id, revision: item.revision));
      } on BackendFailure catch (e) {
        if (!_isCurrent(uid, generation)) return;
        if (e.statusCode == 404) {
          // Sudah terhapus di server / belum pernah tersimpan → sukses.
          affectedMonths.addAll(monthsAffectedByTransaction(item.date));
          confirmed.add((id: item.id, revision: item.revision));
          continue;
        }
        hadError = true;
        if (e.statusCode == null) offline = true;
        break;
      }
    }

    // --- Antrean tabungan: DELETE tertunda LEBIH DULU sebelum POST ---
    // `requestDeleteSavings` tidak mengubah `operation`, jadi endpoint DELETE
    // ditentukan dari operation asli (create*/delete*).
    if (!offline) {
      for (final item in savingsPendingDeletes) {
        if (!_isCurrent(uid, generation)) return;
        final entryDelete = item.operation == SavingsOperation.createEntry ||
            item.operation == SavingsOperation.deleteEntry;
        try {
          if (entryDelete) {
            await savingsApi.deleteEntry(item.id);
          } else {
            await savingsApi.deleteTarget(item.targetId);
          }
          if (!_isCurrent(uid, generation)) return;
          confirmedSavings.add((id: item.id, revision: item.revision));
        } on BackendFailure catch (e) {
          if (!_isCurrent(uid, generation)) return;
          if (e.statusCode == 404) {
            // Sudah terhapus di server (mis. cascade saat target dihapus).
            confirmedSavings.add((id: item.id, revision: item.revision));
            continue;
          }
          if (e.statusCode == 400 || e.statusCode == 409) {
            // Server menolak penghapusan (mis. 409 INSUFFICIENT_SAVINGS):
            // keluarkan dari antrean, muat ulang data server, jangan tahan
            // antrean lain.
            confirmedSavings.add((id: item.id, revision: item.revision));
            savingsRefreshRequested = true;
            hadError = true;
            ref.read(savingsSyncNoticeProvider.notifier).set(
                  savingsErrorMessage(e),
                );
            continue;
          }
          hadError = true;
          if (e.statusCode == null) offline = true;
          break;
        }
      }
    }

    // --- Antrean tabungan: POST target / entry berurutan sesuai seq ---
    if (!offline) {
      final queuedTargetIds = savingsQueue
          .where((q) =>
              q.operation == SavingsOperation.createTarget && !q.isPendingDelete)
          .map((q) => q.id)
          .toSet();

      for (final item in savingsQueue) {
        if (!_isCurrent(uid, generation)) return;
        if (item.status == QueueStatus.failed ||
            item.status == QueueStatus.pendingDelete) {
          continue;
        }
        if (item.serverConfirmed) {
          // POST sudah sukses, hanya snapshot yang gagal.
          confirmedSavings.add((id: item.id, revision: item.revision));
          continue;
        }
        if (item.operation != SavingsOperation.createTarget &&
            item.operation != SavingsOperation.createEntry) {
          continue;
        }

        final revision = await store.markSavingsSending(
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
          if (inFlight.operation == SavingsOperation.createTarget) {
            final serverTarget = await savingsApi.createTarget(
              name: inFlight.name,
              targetAmount: inFlight.targetAmount,
              id: inFlight.id,
            );
            if (!_isCurrent(uid, generation)) return;
            // Replay POST (UUID sama) bisa mengembalikan target lama milik
            // sendiri yang nama/nominalnya sudah diubah secara lokal.
            // Jangan buang perubahan pengguna — kirim PATCH dengan isi lokal.
            if (serverTarget.name != inFlight.name ||
                serverTarget.targetAmount != inFlight.targetAmount) {
              await savingsApi.updateTarget(
                inFlight.id,
                name: inFlight.name,
                targetAmount: inFlight.targetAmount,
              );
              if (!_isCurrent(uid, generation)) return;
            }
            sentTargetThisRun = true;
          } else {
            await savingsApi.createEntry(
              inFlight.targetId,
              type: SavingsEntryType.fromApi(inFlight.type),
              amount: inFlight.amount,
              note: inFlight.note,
              date: inFlight.date,
              id: inFlight.id,
            );
          }
          if (!_isCurrent(uid, generation)) return;
          confirmedSavings.add((id: inFlight.id, revision: revision));
        } on BackendFailure catch (e) {
          if (!_isCurrent(uid, generation)) return;
          final retryable = e.statusCode == null ||
              e.statusCode == 401 ||
              (e.statusCode ?? 0) >= 500;
          if (retryable) {
            await store.markSavingsPending(
              uid,
              inFlight.id,
              expectedRevision: revision,
            );
            _bumpQueue();
            hadError = true;
            if (e.statusCode == null) offline = true;
            break;
          }
          if (e.statusCode == 404 &&
              inFlight.operation == SavingsOperation.createEntry) {
            if (queuedTargetIds.contains(inFlight.targetId)) {
              // Target masih di antrean → tunggu target terkirim lebih dulu.
              await store.markSavingsPending(
                uid,
                inFlight.id,
                expectedRevision: revision,
              );
              _bumpQueue();
              waitingForQueuedTarget = true;
              continue;
            }
            // Target tidak ada di server maupun di antrean: entri yatim tak
            // punya arti lagi. Keluarkan dari antrean (bukan Gagal) dan beri
            // tahu pengguna, tanpa menahan antrean lain.
            await store.removeQueuedSavings(
              uid,
              inFlight.id,
              expectedRevision: revision,
            );
            _bumpQueue();
            savingsRefreshRequested = true;
            ref.read(savingsSyncNoticeProvider.notifier).set(
                  'Target sudah dihapus; entri dibuang dari antrean',
                );
            continue;
          }
          final kind = switch (e.statusCode) {
            409 => switch (e.errorCode) {
                'ID_CONFLICT' => SavingsFailureCode.idConflict,
                'INSUFFICIENT_SAVINGS' => SavingsFailureCode.insufficientSavings,
                _ => SavingsFailureCode.other,
              },
            400 => SavingsFailureCode.badRequest,
            _ => SavingsFailureCode.badRequest,
          };
          await store.markSavingsFailed(
            uid,
            inFlight.id,
            expectedRevision: revision,
            kind: kind,
            reason: e.errorMessage,
          );
          _bumpQueue();
        }
      }
    }

    if (offline) {
      ref.read(offlineStatusProvider.notifier).reportOffline();
    }

    final needSnapshot = confirmed.isNotEmpty ||
        confirmedSavings.isNotEmpty ||
        effectiveForce ||
        savingsRefreshRequested;
    if (!needSnapshot) return;

    // Jangan menyentuh API /savings bila tidak ada aktivitas tabungan atau
    // pull-to-refresh eksplisit; bagian cache tabungan yang lama tetap
    // dipertahankan. Pemulihan banner offline cukup memastikan snapshot utama
    // (summary/riwayat) berhasil diambil dari server.
    final needSavingsSnapshot = forceRefresh ||
        confirmedSavings.isNotEmpty ||
        savingsRefreshRequested ||
        savingsQueue.isNotEmpty ||
        savingsPendingDeletes.isNotEmpty;

    OfflineSnapshot? snapshot;
    if (!offline) {
      try {
        final previousSnapshot = needSavingsSnapshot
            ? null
            : await store.readSnapshot(uid);
        final futures = <Future<Object>>[
          api.getSummary(),
          api.listTransactions(limit: kRecentTransactionsLimit),
          api.listTransactions(limit: kTransactionsPageLimit),
        ];
        if (needSavingsSnapshot) futures.add(savingsApi.getTargets());
        final results = await Future.wait(futures);
        if (!_isCurrent(uid, generation)) return;
        final recentPage = results[1] as TransactionPage;
        final historyPage = results[2] as TransactionPage;
        final savingsTargets = needSavingsSnapshot
            ? results[3] as List<SavingsTarget>
            : null;
        // Cache hanya halaman pertama riwayat tiap target; halaman berikutnya
        // dimuat online saat pengguna membuka detail target.
        final entryPages = <String, SavingsEntryPage>{};
        if (savingsTargets != null) {
          await Future.wait(savingsTargets.map((target) async {
            try {
              entryPages[target.id] = await savingsApi.listEntries(
                target.id,
                limit: kTransactionsPageLimit,
              );
            } on BackendFailure catch (e) {
              if (e.statusCode == 404) return;
              rethrow;
            }
          }));
        }
        if (!_isCurrent(uid, generation)) return;
        snapshot = OfflineSnapshot(
          summary: results[0] as TransactionSummary,
          recent: recentPage.items,
          historyFirstPage: historyPage,
          savingsTargets: savingsTargets ?? previousSnapshot?.savingsTargets,
          savingsEntryFirstPages: savingsTargets == null
              ? previousSnapshot?.savingsEntryFirstPages
              : entryPages,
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
      for (final entry in confirmedSavings) {
        await store.markSavingsServerConfirmed(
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
      for (final entry in confirmedSavings) {
        await txn.removeQueuedSavings(
          uid,
          entry.id,
          expectedRevision: entry.revision,
        );
      }
      await txn.saveSnapshot(uid, freshSnapshot);
    });
    if (!_isCurrent(uid, generation)) return;
    _bumpQueue();
    final remainingQueue = await store.readQueue(uid);
    final remainingSavingsQueue = await store.readSavingsQueue(uid);
    ref.read(offlineStatusProvider.notifier).reportOnline(
          syncedAt: freshSnapshot.cachedAt,
          cachedAt: freshSnapshot.cachedAt,
        );
    _applySnapshotToControllers(
      freshSnapshot,
      remainingQueue,
      remainingSavingsQueue,
    );
    // Segarkan cache statistik bulan berjalan & bulan terpilih meski layar
    // Statistik belum pernah dibuka. Kegagalan statistik tidak menggagalkan sync.
    await ref.read(statisticsControllerProvider.notifier).refreshAfterSync(
          uid: uid,
          affectedMonths: affectedMonths,
        );
    if (!offline &&
        (!hadError || (waitingForQueuedTarget && sentTargetThisRun))) {
      _resyncRequested = true;
    }
  }

  void _applySnapshotToControllers(
    OfflineSnapshot snapshot,
    List<QueuedTransaction> queue,
    List<SavingsQueueItem> savingsQueue,
  ) {
    ref.read(transactionSummaryControllerProvider.notifier).applyServerData(
          snapshot.summary!,
          queue,
          savingsQueue: savingsQueue,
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
