import 'dart:convert';

import '../../transactions/models/queued_transaction.dart';

enum SavingsOperation {
  createTarget('create_target'),
  deleteTarget('delete_target'),
  createEntry('create_entry'),
  deleteEntry('delete_entry');

  const SavingsOperation(this.dbValue);
  final String dbValue;

  static SavingsOperation fromDb(String value) {
    for (final op in SavingsOperation.values) {
      if (op.dbValue == value) return op;
    }
    throw ArgumentError('Unknown savings operation: $value');
  }
}

enum SavingsFailureCode {
  badRequest('bad_request'),
  idConflict('ID_CONFLICT'),
  insufficientSavings('INSUFFICIENT_SAVINGS'),
  targetDeleted('target_deleted'),
  other('other');

  const SavingsFailureCode(this.dbValue);
  final String dbValue;

  static SavingsFailureCode? fromDb(String? value) {
    if (value == null) return null;
    for (final code in SavingsFailureCode.values) {
      if (code.dbValue == value) return code;
    }
    return SavingsFailureCode.other;
  }
}

/// Satu catatan di antrean offline tabungan. `id` adalah UUID v4 buatan client
/// (untuk `create_target` / `create_entry`) atau UUID entri/target yang akan
/// dihapus (`pending_delete`). Semua mutasi memakai `revision` + `status`.
class SavingsQueueItem {
  const SavingsQueueItem({
    required this.id,
    required this.accountUid,
    required this.operation,
    required this.targetId,
    required this.payload,
    required this.status,
    required this.attempted,
    required this.revision,
    required this.seq,
    required this.createdAt,
    required this.updatedAt,
    this.entryId,
    this.serverConfirmed = false,
    this.failureCode,
    this.failureReason,
  });

  final String id;
  final String accountUid;
  final SavingsOperation operation;
  final String targetId;
  final String? entryId;
  final Map<String, dynamic> payload;
  final QueueStatus status;
  final bool attempted;
  final bool serverConfirmed;
  final SavingsFailureCode? failureCode;
  final String? failureReason;
  final int revision;
  final int seq;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool get isPendingDelete => status == QueueStatus.pendingDelete;
  bool get isTargetOperation =>
      operation == SavingsOperation.createTarget ||
      operation == SavingsOperation.deleteTarget;

  String get name => payload['name'] as String? ?? '';
  int get targetAmount => (payload['targetAmount'] as num?)?.toInt() ?? 0;
  String get type => payload['type'] as String? ?? 'deposit';
  int get amount => (payload['amount'] as num?)?.toInt() ?? 0;
  String get note => payload['note'] as String? ?? '';
  String get date => payload['date'] as String? ?? '';

  Map<String, dynamic> toDbRow() => <String, dynamic>{
        'id': id,
        'account_uid': accountUid,
        'operation': operation.dbValue,
        'target_id': targetId,
        'entry_id': entryId,
        'payload': jsonEncode(payload),
        'status': status.dbValue,
        'attempted': attempted ? 1 : 0,
        'server_confirmed': serverConfirmed ? 1 : 0,
        'failure_code': failureCode?.dbValue,
        'failure_reason': failureReason,
        'revision': revision,
        'seq': seq,
        'created_at_ms': createdAt.millisecondsSinceEpoch,
        'updated_at_ms': updatedAt.millisecondsSinceEpoch,
      };

  static SavingsQueueItem fromDbRow(Map<String, Object?> row) {
    final rawPayload = row['payload'] as String?;
    return SavingsQueueItem(
      id: row['id'] as String,
      accountUid: row['account_uid'] as String,
      operation: SavingsOperation.fromDb(row['operation'] as String),
      targetId: row['target_id'] as String,
      entryId: row['entry_id'] as String?,
      payload: rawPayload == null || rawPayload.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(rawPayload) as Map<String, dynamic>,
      status: QueueStatus.fromDb(row['status'] as String),
      attempted: (row['attempted'] as int?) == 1,
      serverConfirmed: (row['server_confirmed'] as int?) == 1,
      failureCode: SavingsFailureCode.fromDb(row['failure_code'] as String?),
      failureReason: row['failure_reason'] as String?,
      revision: (row['revision'] as num).toInt(),
      seq: (row['seq'] as num).toInt(),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (row['created_at_ms'] as num).toInt(),
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        (row['updated_at_ms'] as num).toInt(),
      ),
    );
  }

  SavingsQueueItem copyWith({
    String? id,
    SavingsOperation? operation,
    String? targetId,
    String? entryId,
    Map<String, dynamic>? payload,
    QueueStatus? status,
    bool? attempted,
    bool? serverConfirmed,
    SavingsFailureCode? failureCode,
    bool clearFailure = false,
    String? failureReason,
    bool clearFailureReason = false,
    int? revision,
    int? seq,
    DateTime? updatedAt,
  }) {
    return SavingsQueueItem(
      id: id ?? this.id,
      accountUid: accountUid,
      operation: operation ?? this.operation,
      targetId: targetId ?? this.targetId,
      entryId: entryId ?? this.entryId,
      payload: payload ?? this.payload,
      status: status ?? this.status,
      attempted: attempted ?? this.attempted,
      serverConfirmed: serverConfirmed ?? this.serverConfirmed,
      failureCode: clearFailure ? null : (failureCode ?? this.failureCode),
      failureReason:
          clearFailureReason ? null : (failureReason ?? this.failureReason),
      revision: revision ?? this.revision,
      seq: seq ?? this.seq,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
