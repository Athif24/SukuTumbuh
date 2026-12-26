class TransactionSummary {
  const TransactionSummary({
    required this.totalIncome,
    required this.totalExpense,
    required this.balance,
    this.totalSavings = 0,
  });

  final int totalIncome;
  final int totalExpense;
  /// Total uang yang sedang ditabung (deposit - withdraw).
  final int totalSavings;
  /// Saldo tersedia = income - expense - totalSavings (sudah dikurangi tabungan).
  final int balance;

  factory TransactionSummary.fromJson(Map<String, dynamic> json) {
    return TransactionSummary(
      totalIncome: (json['totalIncome'] as num).toInt(),
      totalExpense: (json['totalExpense'] as num).toInt(),
      totalSavings: (json['totalSavings'] as num?)?.toInt() ?? 0,
      balance: (json['balance'] as num).toInt(),
    );
  }

  static const zero = TransactionSummary(
    totalIncome: 0,
    totalExpense: 0,
    balance: 0,
  );
}
