import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../features/savings/models/queued_savings.dart';
import '../../features/transactions/models/offline_snapshot.dart';
import '../../features/transactions/models/queued_transaction.dart';
import '../../features/transactions/models/transaction.dart';
import 'offline_database.dart';
import 'offline_store.dart';

/// Implementasi [OfflineStore] dengan SQLite asli (sqflite).
/// Setiap query/mutasi memfilter `account_uid` dan mutasi antrean memakai
/// pengecekan `revision` + `status` agar aman terhadap race saat pengiriman.
class SqfliteOfflineStore implements OfflineStore {
  SqfliteOfflineStore(Database database)
      : _db = database,
        _executor = database;

  SqfliteOfflineStore._fromExecutor(DatabaseExecutor executor)
      : _db = null,
        _executor = executor;

  final Database? _db;
  final DatabaseExecutor _executor;

  static Future<SqfliteOfflineStore> open({String? path}) async {
    return SqfliteOfflineStore(await OfflineDatabase.open(path: path));
  }

  @override
  Future<T> transaction<T>(Future<T> Function(OfflineStore store) action) {
    final db = _db;
    if (db == null) return action(this);
    return db.transaction((txn) => action(SqfliteOfflineStore._fromExecutor(txn)));
  }

  @override
  Future<void> saveCache(String uid, String key, String payload) async {
    await _executor.insert(
      OfflineDatabase.tableCache,
      <String, Object?>{
        'account_uid': uid,
        'key': key,
        'payload': payload,
        'updated_at_ms': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<String?> readCache(String uid, String key) async {
    final rows = await _executor.query(
      OfflineDatabase.tableCache,
      columns: ['payload'],
      where: 'account_uid = ? AND key = ?',
      whereArgs: [uid, key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['payload'] as String?;
  }

  @override
  Future<void> deleteCache(String uid, String key) async {
    await _executor.delete(
      OfflineDatabase.tableCache,
      where: 'account_uid = ? AND key = ?',
      whereArgs: [uid, key],
    );
  }

  @override
  Future<void> saveSnapshot(String uid, OfflineSnapshot snapshot) async {
    await saveCache(uid, 'snapshot', jsonEncode(snapshot.toJson()));
  }

  @override
  Future<OfflineSnapshot?> readSnapshot(String uid) async {
    final payload = await readCache(uid, 'snapshot');
    if (payload == null) return null;
    return OfflineSnapshot.fromJson(
      jsonDecode(payload) as Map<String, dynamic>,
    );
  }

  @override
  Future<List<QueuedTransaction>> readQueue(
    String uid, {
    bool includePendingDelete = false,
  }) async {
    final where = includePendingDelete
        ? 'account_uid = ?'
        : "account_uid = ? AND status != 'pending_delete'";
    final rows = await _executor.query(
      OfflineDatabase.tableOutbox,
      where: where,
      whereArgs: [uid],
      orderBy: 'created_at_ms ASC, id ASC',
    );
    return rows.map(_mapRow).toList();
  }

  @override
  Future<QueuedTransaction?> getQueued(String uid, String id) async {
    final rows = await _executor.query(
      OfflineDatabase.tableOutbox,
      where: 'account_uid = ? AND id = ?',
      whereArgs: [uid, id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _mapRow(rows.first);
  }

  @override
  Future<void> enqueue({
    required String uid,
    required String id,
    required TransactionType type,
    required int amount,
    required String description,
    required String date,
    required DateTime now,
  }) async {
    final ms = now.millisecondsSinceEpoch;
    await _executor.insert(
      OfflineDatabase.tableOutbox,
      <String, Object?>{
        'id': id,
        'account_uid': uid,
        'type': type.apiValue,
        'amount': amount,
        'description': description,
        'date': date,
        'status': QueueStatus.pending.dbValue,
        'attempted': 0,
        'server_confirmed': 0,
        'failure_kind': null,
        'failure_reason': null,
        'revision': 1,
        'created_at_ms': ms,
        'updated_at_ms': ms,
      },
    );
  }

  @override
  Future<int?> markSending(
    String uid,
    String id, {
    required int expectedRevision,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final changed = await _executor.rawUpdate(
      "UPDATE outbox SET status = 'sending', attempted = 1, "
      'revision = revision + 1, failure_kind = NULL, failure_reason = NULL, '
      'updated_at_ms = ? '
      'WHERE id = ? AND account_uid = ? AND revision = ? '
      "AND status IN ('pending', 'failed')",
      [now, id, uid, expectedRevision],
    );
    return changed == 0 ? null : expectedRevision + 1;
  }

  @override
  Future<bool> markPending(
    String uid,
    String id, {
    required int expectedRevision,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final changed = await _executor.rawUpdate(
      "UPDATE outbox SET status = 'pending', "
      'failure_kind = NULL, failure_reason = NULL, updated_at_ms = ? '
      'WHERE id = ? AND account_uid = ? AND revision = ? '
      "AND status IN ('pending', 'sending')",
      [now, id, uid, expectedRevision],
    );
    return changed > 0;
  }

  @override
  Future<bool> markServerConfirmed(
    String uid,
    String id, {
    required int expectedRevision,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final changed = await _executor.rawUpdate(
      "UPDATE outbox SET status = 'pending', attempted = 1, "
      'server_confirmed = 1, failure_kind = NULL, failure_reason = NULL, '
      'updated_at_ms = ? '
      'WHERE id = ? AND account_uid = ? AND revision = ? '
      "AND status = 'sending'",
      [now, id, uid, expectedRevision],
    );
    return changed > 0;
  }

  @override
  Future<bool> markFailed(
    String uid,
    String id, {
    required int expectedRevision,
    required QueueFailureKind kind,
    String? reason,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final changed = await _executor.rawUpdate(
      "UPDATE outbox SET status = 'failed', failure_kind = ?, "
      'failure_reason = ?, updated_at_ms = ? '
      'WHERE id = ? AND account_uid = ? AND revision = ? '
      "AND status = 'sending'",
      [kind.dbValue, reason, now, id, uid, expectedRevision],
    );
    return changed > 0;
  }

  @override
  Future<bool> updateQueued(
    String uid,
    String id, {
    required int expectedRevision,
    TransactionType? type,
    int? amount,
    String? description,
    String? date,
    String? newId,
    bool resetToPending = false,
    bool clearAttempted = false,
    bool clearServerConfirmed = false,
    DateTime? now,
  }) async {
    return transaction((txn) async {
      final current = await txn.getQueued(uid, id);
      if (current == null || current.revision != expectedRevision) return false;
      if (current.isPendingDelete) return false;
      if (current.status == QueueStatus.sending) return false;
      if (current.status == QueueStatus.failed && !resetToPending) return false;
      if (newId != null) {
        if (current.failureKind != QueueFailureKind.conflict) return false;
        if (await txn.getQueued(uid, newId) != null) return false;
      }

      final typeValue = type?.apiValue;
      await (txn as SqfliteOfflineStore)._executor.update(
        OfflineDatabase.tableOutbox,
        <String, Object?>{
          'id': ?newId,
          'type': ?typeValue,
          'amount': ?amount,
          'description': ?description,
          'date': ?date,
          if (resetToPending) 'status': QueueStatus.pending.dbValue,
          if (clearAttempted) 'attempted': 0,
          if (clearServerConfirmed) 'server_confirmed': 0,
          if (resetToPending || newId != null) ...{
            'failure_kind': null,
            'failure_reason': null,
          },
          'revision': expectedRevision + 1,
          'updated_at_ms': (now ?? DateTime.now()).millisecondsSinceEpoch,
        },
        where: 'id = ? AND account_uid = ? AND revision = ?',
        whereArgs: [id, uid, expectedRevision],
      );
      return true;
    });
  }

  @override
  Future<bool?> requestDelete(
    String uid,
    String id, {
    int? expectedRevision,
  }) async {
    return transaction((txn) async {
      final current = await txn.getQueued(uid, id);
      if (current == null) return null;
      if (expectedRevision != null && current.revision != expectedRevision) {
        return null;
      }
      if (current.status == QueueStatus.sending) return null;
      if (current.isPendingDelete) return false;

      if (!current.attempted) {
        await txn.removeQueued(uid, id, expectedRevision: current.revision);
        return true;
      }

      await (txn as SqfliteOfflineStore)._executor.update(
        OfflineDatabase.tableOutbox,
        <String, Object?>{
          'status': QueueStatus.pendingDelete.dbValue,
          'failure_kind': null,
          'failure_reason': null,
          'revision': current.revision + 1,
          'updated_at_ms': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'id = ? AND account_uid = ? AND revision = ?',
        whereArgs: [id, uid, current.revision],
      );
      return false;
    });
  }

  @override
  Future<bool> removeQueued(
    String uid,
    String id, {
    int? expectedRevision,
  }) async {
    final args = <Object?>[id, uid];
    var where = 'id = ? AND account_uid = ?';
    if (expectedRevision != null) {
      where += ' AND revision = ?';
      args.add(expectedRevision);
    }
    final changed = await _executor.delete(
      OfflineDatabase.tableOutbox,
      where: where,
      whereArgs: args,
    );
    return changed > 0;
  }

  @override
  Future<List<QueuedTransaction>> readPendingDelete(String uid) async {
    final rows = await _executor.query(
      OfflineDatabase.tableOutbox,
      where: "account_uid = ? AND status = 'pending_delete'",
      whereArgs: [uid],
      orderBy: 'created_at_ms ASC, id ASC',
    );
    return rows.map(_mapRow).toList();
  }

  @override
  Future<int> pendingCount(String uid) async {
    final tx = await _executor.query(
      OfflineDatabase.tableOutbox,
      columns: ['COUNT(*) AS count'],
      where: "account_uid = ? AND status != 'pending_delete'",
      whereArgs: [uid],
    );
    final savings = await _executor.query(
      OfflineDatabase.tableSavingsOutbox,
      columns: ['COUNT(*) AS count'],
      where: "account_uid = ? AND status != 'pending_delete'",
      whereArgs: [uid],
    );
    return ((tx.first['count'] as int?) ?? 0) +
        ((savings.first['count'] as int?) ?? 0);
  }

  @override
  Future<void> resetStaleSending(String uid) async {
    await _executor.rawUpdate(
      "UPDATE outbox SET status = 'pending', revision = revision + 1, "
      'updated_at_ms = ? '
      "WHERE account_uid = ? AND status = 'sending'",
      [DateTime.now().millisecondsSinceEpoch, uid],
    );
  }

  @override
  Future<List<SavingsQueueItem>> readSavingsQueue(
    String uid, {
    bool includePendingDelete = false,
  }) async {
    final where = includePendingDelete
        ? 'account_uid = ?'
        : "account_uid = ? AND status != 'pending_delete'";
    final rows = await _executor.query(
      OfflineDatabase.tableSavingsOutbox,
      where: where,
      whereArgs: [uid],
      orderBy: 'seq ASC, id ASC',
    );
    return rows.map(_mapSavingsRow).toList();
  }

  @override
  Future<SavingsQueueItem?> getQueuedSavings(String uid, String id) async {
    final rows = await _executor.query(
      OfflineDatabase.tableSavingsOutbox,
      where: 'account_uid = ? AND id = ?',
      whereArgs: [uid, id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _mapSavingsRow(rows.first);
  }

  @override
  Future<SavingsQueueItem> enqueueSavings({
    required String uid,
    required String id,
    required SavingsOperation operation,
    required String targetId,
    required Map<String, dynamic> payload,
    required DateTime now,
    String? entryId,
    bool attempted = false,
  }) {
    return transaction((txn) async {
      final executor = (txn as SqfliteOfflineStore)._executor;
      final seqRows = await executor.rawQuery(
        'SELECT COALESCE(MAX(seq), 0) + 1 AS next_seq '
        'FROM ${OfflineDatabase.tableSavingsOutbox}',
      );
      final seq = (seqRows.first['next_seq'] as num).toInt();
      final item = SavingsQueueItem(
        id: id,
        accountUid: uid,
        operation: operation,
        targetId: targetId,
        entryId: entryId,
        payload: payload,
        status: QueueStatus.pending,
        attempted: attempted,
        revision: 1,
        seq: seq,
        createdAt: now,
        updatedAt: now,
      );
      await executor.insert(
        OfflineDatabase.tableSavingsOutbox,
        item.toDbRow(),
      );
      return item;
    });
  }

  @override
  Future<int?> markSavingsSending(
    String uid,
    String id, {
    required int expectedRevision,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final changed = await _executor.rawUpdate(
      "UPDATE savings_outbox SET status = 'sending', attempted = 1, "
      'revision = revision + 1, failure_code = NULL, failure_reason = NULL, '
      'updated_at_ms = ? '
      'WHERE id = ? AND account_uid = ? AND revision = ? '
      "AND status IN ('pending', 'failed')",
      [now, id, uid, expectedRevision],
    );
    return changed == 0 ? null : expectedRevision + 1;
  }

  @override
  Future<bool> markSavingsPending(
    String uid,
    String id, {
    required int expectedRevision,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final changed = await _executor.rawUpdate(
      "UPDATE savings_outbox SET status = 'pending', "
      'failure_code = NULL, failure_reason = NULL, updated_at_ms = ? '
      'WHERE id = ? AND account_uid = ? AND revision = ? '
      "AND status IN ('pending', 'sending')",
      [now, id, uid, expectedRevision],
    );
    return changed > 0;
  }

  @override
  Future<bool> markSavingsServerConfirmed(
    String uid,
    String id, {
    required int expectedRevision,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final changed = await _executor.rawUpdate(
      "UPDATE savings_outbox SET status = 'pending', attempted = 1, "
      'server_confirmed = 1, failure_code = NULL, failure_reason = NULL, '
      'updated_at_ms = ? '
      'WHERE id = ? AND account_uid = ? AND revision = ? '
      "AND status = 'sending'",
      [now, id, uid, expectedRevision],
    );
    return changed > 0;
  }

  @override
  Future<bool> markSavingsFailed(
    String uid,
    String id, {
    required int expectedRevision,
    required SavingsFailureCode kind,
    String? reason,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final changed = await _executor.rawUpdate(
      "UPDATE savings_outbox SET status = 'failed', failure_code = ?, "
      'failure_reason = ?, updated_at_ms = ? '
      'WHERE id = ? AND account_uid = ? AND revision = ? '
      "AND status = 'sending'",
      [kind.dbValue, reason, now, id, uid, expectedRevision],
    );
    return changed > 0;
  }

  @override
  Future<bool> updateQueuedSavings(
    String uid,
    String id, {
    required int expectedRevision,
    Map<String, dynamic>? payload,
    String? newId,
    bool resetToPending = false,
    bool clearAttempted = false,
    bool clearServerConfirmed = false,
    DateTime? now,
  }) {
    return transaction((txn) async {
      final current = await txn.getQueuedSavings(uid, id);
      if (current == null || current.revision != expectedRevision) return false;
      if (current.isPendingDelete) return false;
      if (current.status == QueueStatus.sending) return false;
      if (current.status == QueueStatus.failed && !resetToPending) return false;
      if (newId != null) {
        if (current.failureCode != SavingsFailureCode.idConflict) return false;
        if (await txn.getQueuedSavings(uid, newId) != null) return false;
      }

      await (txn as SqfliteOfflineStore)._executor.update(
        OfflineDatabase.tableSavingsOutbox,
        <String, Object?>{
          'id': ?newId,
          'payload': payload == null ? null : jsonEncode(payload),
          if (resetToPending) 'status': QueueStatus.pending.dbValue,
          if (clearAttempted) 'attempted': 0,
          if (clearServerConfirmed) 'server_confirmed': 0,
          if (resetToPending || newId != null) ...{
            'failure_code': null,
            'failure_reason': null,
          },
          'revision': expectedRevision + 1,
          'updated_at_ms': (now ?? DateTime.now()).millisecondsSinceEpoch,
        },
        where: 'id = ? AND account_uid = ? AND revision = ?',
        whereArgs: [id, uid, expectedRevision],
      );
      return true;
    });
  }

  @override
  Future<bool?> requestDeleteSavings(
    String uid,
    String id, {
    int? expectedRevision,
  }) {
    return transaction((txn) async {
      final current = await txn.getQueuedSavings(uid, id);
      if (current == null) return null;
      if (expectedRevision != null && current.revision != expectedRevision) {
        return null;
      }
      if (current.status == QueueStatus.sending) return null;
      if (current.isPendingDelete) return false;

      if (!current.attempted) {
        await txn.removeQueuedSavings(
          uid,
          id,
          expectedRevision: current.revision,
        );
        return true;
      }

      await (txn as SqfliteOfflineStore)._executor.update(
        OfflineDatabase.tableSavingsOutbox,
        <String, Object?>{
          'status': QueueStatus.pendingDelete.dbValue,
          'failure_code': null,
          'failure_reason': null,
          'revision': current.revision + 1,
          'updated_at_ms': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'id = ? AND account_uid = ? AND revision = ?',
        whereArgs: [id, uid, current.revision],
      );
      return false;
    });
  }

  @override
  Future<bool> removeQueuedSavings(
    String uid,
    String id, {
    int? expectedRevision,
  }) async {
    final args = <Object?>[id, uid];
    var where = 'id = ? AND account_uid = ?';
    if (expectedRevision != null) {
      where += ' AND revision = ?';
      args.add(expectedRevision);
    }
    final changed = await _executor.delete(
      OfflineDatabase.tableSavingsOutbox,
      where: where,
      whereArgs: args,
    );
    return changed > 0;
  }

  @override
  Future<List<SavingsQueueItem>> readSavingsPendingDelete(String uid) async {
    final rows = await _executor.query(
      OfflineDatabase.tableSavingsOutbox,
      where: "account_uid = ? AND status = 'pending_delete'",
      whereArgs: [uid],
      orderBy: 'seq ASC, id ASC',
    );
    return rows.map(_mapSavingsRow).toList();
  }

  @override
  Future<void> resetStaleSavingsSending(String uid) async {
    await _executor.rawUpdate(
      "UPDATE savings_outbox SET status = 'pending', revision = revision + 1, "
      'updated_at_ms = ? '
      "WHERE account_uid = ? AND status = 'sending'",
      [DateTime.now().millisecondsSinceEpoch, uid],
    );
  }

  @override
  Future<void> clearAccount(String uid) async {
    await transaction((txn) async {
      await (txn as SqfliteOfflineStore)._executor.delete(
        OfflineDatabase.tableCache,
        where: 'account_uid = ?',
        whereArgs: [uid],
      );
      await txn._executor.delete(
        OfflineDatabase.tableOutbox,
        where: 'account_uid = ?',
        whereArgs: [uid],
      );
      await txn._executor.delete(
        OfflineDatabase.tableSavingsOutbox,
        where: 'account_uid = ?',
        whereArgs: [uid],
      );
    });
  }

  static SavingsQueueItem _mapSavingsRow(Map<String, Object?> row) =>
      SavingsQueueItem.fromDbRow(row);

  static QueuedTransaction _mapRow(Map<String, Object?> row) {
    return QueuedTransaction(
      id: row['id'] as String,
      accountUid: row['account_uid'] as String,
      type: TransactionType.fromApi(row['type'] as String),
      amount: (row['amount'] as num).toInt(),
      description: row['description'] as String,
      date: row['date'] as String,
      status: QueueStatus.fromDb(row['status'] as String),
      attempted: (row['attempted'] as int) == 1,
      serverConfirmed: (row['server_confirmed'] as int?) == 1,
      failureKind: QueueFailureKind.fromDb(row['failure_kind'] as String?),
      failureReason: row['failure_reason'] as String?,
      revision: (row['revision'] as num).toInt(),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (row['created_at_ms'] as num).toInt(),
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        (row['updated_at_ms'] as num).toInt(),
      ),
    );
  }
}
