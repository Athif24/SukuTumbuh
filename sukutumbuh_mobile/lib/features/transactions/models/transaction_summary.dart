class TransactionSummary {
  const TransactionSummary({
    required this.totalIncome,
    required this.totalExpense,
    required this.balance,
  });

  final int totalIncome;
  final int totalExpense;
  final int balance;

  factory TransactionSummary.fromJson(Map<String, dynamic> json) {
    return TransactionSummary(
      totalIncome: (json['totalIncome'] as num).toInt(),
      totalExpense: (json['totalExpense'] as num).toInt(),
      balance: (json['balance'] as num).toInt(),
    );
  }

  static const zero = TransactionSummary(
    totalIncome: 0,
    totalExpense: 0,
    balance: 0,
  );
}
