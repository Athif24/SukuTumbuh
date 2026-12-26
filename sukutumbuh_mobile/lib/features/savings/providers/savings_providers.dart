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

class SavingsQueueController extends Notifier<void> {
  @override
  void build() {}

  String? get _uid => ref.read(authGatewayProvider).currentUser?.uid;

  void _triggerSync() {
    unawaited(
      ref.read(offlineSyncControllerProvider.notifier).sync().catchError((
        Object _,
      ) {}),
    );
  }

  void _bumpQueue() => ref.read(queueRevisionProvider.notifier).bump();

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

  /// Ubah nama/nominal target yang MASIH di antrean. Target yang sudah ada di
  /// server tidak bisa diubah lewat jalur ini.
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
      // Entri yang belum terkirim tak punya arti lagi setelah target dibuang.
      final children = await store.readSavingsQueue(uid,
          includePendingDelete: true);
      for (final child in children) {
        if (child.targetId != id ||
            child.isPendingDelete ||
            child.operation != SavingsOperation.createEntry) {
          continue;
        }
        await store.requestDeleteSavings(
          uid,
          child.id,
          expectedRevision: child.revision,
        );
      }
      _bumpQueue();
      _triggerSync();
      return;
    }

    await ref.read(savingsApiProvider).deleteTarget(id);
    _bumpQueue();
    _triggerSync();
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
      _bumpQueue();
      _triggerSync();
      return;
    }

    await ref.read(savingsApiProvider).deleteEntry(id);
    _bumpQueue();
    _triggerSync();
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
    _bumpQueue();
  }
}

final savingsQueueControllerProvider =
    NotifierProvider<SavingsQueueController, void>(
  SavingsQueueController.new,
);
