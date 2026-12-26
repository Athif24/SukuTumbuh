import 'transaction.dart';

enum QueueStatus {
  pending('pending'),
  sending('sending'),
  failed('failed'),
  pendingDelete('pending_delete');

  const QueueStatus(this.dbValue);
  final String dbValue;

  static QueueStatus fromDb(String value) {
    for (final status in QueueStatus.values) {
      if (status.dbValue == value) return status;
    }
    throw ArgumentError('Unknown queue status: $value');
  }
}

enum QueueFailureKind {
  badRequest('bad_request'),
  conflict('conflict'),
  other('other');

  const QueueFailureKind(this.dbValue);
  final String dbValue;

  static QueueFailureKind? fromDb(String? value) {
    if (value == null) return null;
    for (final kind in QueueFailureKind.values) {
      if (kind.dbValue == value) return kind;
    }
    return QueueFailureKind.other;
  }
}

/// Satu catatan di antrean offline. `id` adalah UUID v4 yang dibuat client
/// dan dipakai ulang untuk idempotensi POST /transactions.
class QueuedTransaction {
  const QueuedTransaction({
    required this.id,
    required this.accountUid,
    required this.type,
    required this.amount,
    required this.description,
    required this.date,
    required this.status,
    required this.attempted,
    required this.revision,
    required this.createdAt,
    required this.updatedAt,
    this.failureKind,
    this.failureReason,
    this.serverConfirmed = false,
  });

  final String id;
  final String accountUid;
  final TransactionType type;
  final int amount;
  final String description;
  final String date;
  final QueueStatus status;
  /// Penanda "pernah dicoba kirim" (POST sudah pernah dilepas, termasuk bila
  /// respons hilang). Menentukan apakah hapus lokal harus jadi DELETE tertunda.
  final bool attempted;
  /// POST dengan UUID ini sudah dikonfirmasi berhasil di server (201/200),
  /// meski snapshot belum sempat tersimpan. Saldo server sudah memuatnya,
  /// sehingga tidak boleh ditambahkan lagi ke saldo sementara.
  final bool serverConfirmed;
  final QueueFailureKind? failureKind;
  final String? failureReason;
  final int revision;
  final DateTime createdAt;
  final DateTime updatedAt;

  TransactionItem toTransactionItem() => TransactionItem(
        id: id,
        type: type,
        amount: amount,
        description: description,
        date: date,
        createdAt: createdAt,
      );

  bool get isPendingDelete => status == QueueStatus.pendingDelete;

  QueuedTransaction copyWith({
    String? id,
    TransactionType? type,
    int? amount,
    String? description,
    String? date,
    QueueStatus? status,
    bool? attempted,
    bool? serverConfirmed,
    QueueFailureKind? failureKind,
    bool clearFailure = false,
    String? failureReason,
    bool clearFailureReason = false,
    int? revision,
    DateTime? updatedAt,
  }) {
    return QueuedTransaction(
      id: id ?? this.id,
      accountUid: accountUid,
      type: type ?? this.type,
      amount: amount ?? this.amount,
      description: description ?? this.description,
      date: date ?? this.date,
      status: status ?? this.status,
      attempted: attempted ?? this.attempted,
      serverConfirmed: serverConfirmed ?? this.serverConfirmed,
      failureKind:
          clearFailure ? null : (failureKind ?? this.failureKind),
      failureReason: clearFailureReason
          ? null
          : (failureReason ?? this.failureReason),
      revision: revision ?? this.revision,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
