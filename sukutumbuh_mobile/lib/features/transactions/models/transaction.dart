enum TransactionType {
  income('income'),
  expense('expense');

  const TransactionType(this.apiValue);
  final String apiValue;

  static TransactionType fromApi(String value) {
    for (final t in TransactionType.values) {
      if (t.apiValue == value) return t;
    }
    throw ArgumentError('Unknown transaction type: $value');
  }
}

class TransactionItem {
  const TransactionItem({
    required this.id,
    required this.type,
    required this.amount,
    required this.description,
    required this.date,
    required this.createdAt,
  });

  final String id;
  final TransactionType type;
  final int amount;
  final String description;
  final String date; // YYYY-MM-DD
  final DateTime createdAt;

  factory TransactionItem.fromJson(Map<String, dynamic> json) {
    return TransactionItem(
      id: json['id'] as String,
      type: TransactionType.fromApi(json['type'] as String),
      amount: (json['amount'] as num).toInt(),
      description: json['description'] as String,
      date: json['date'] as String,
      createdAt: DateTime.parse(json['createdAt'] as String),
    );
  }

  bool get isIncome => type == TransactionType.income;
}
