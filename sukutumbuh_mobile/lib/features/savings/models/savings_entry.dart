enum SavingsEntryType {
  deposit('deposit'),
  withdraw('withdraw');

  const SavingsEntryType(this.apiValue);
  final String apiValue;

  static SavingsEntryType fromApi(String value) {
    for (final type in SavingsEntryType.values) {
      if (type.apiValue == value) return type;
    }
    throw ArgumentError('Unknown savings entry type: $value');
  }

  String get label => this == SavingsEntryType.deposit ? 'Setor' : 'Tarik';
}

class SavingsEntry {
  const SavingsEntry({
    required this.id,
    required this.targetId,
    required this.type,
    required this.amount,
    required this.note,
    required this.date,
    required this.createdAt,
  });

  final String id;
  final String targetId;
  final SavingsEntryType type;
  final int amount;
  final String note;
  final String date;
  final DateTime createdAt;

  int get signedAmount =>
      type == SavingsEntryType.deposit ? amount : -amount;

  factory SavingsEntry.fromJson(Map<String, dynamic> json) => SavingsEntry(
        id: json['id'] as String,
        targetId: json['targetId'] as String,
        type: SavingsEntryType.fromApi(json['type'] as String),
        amount: (json['amount'] as num).toInt(),
        note: (json['note'] as String?) ?? '',
        date: json['date'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'targetId': targetId,
        'type': type.apiValue,
        'amount': amount,
        'note': note,
        'date': date,
        'createdAt': createdAt.toIso8601String(),
      };
}
