class TransactionStatistics {
  const TransactionStatistics({
    required this.month,
    required this.today,
    required this.firstTransactionDate,
    required this.selected,
    required this.weekDivisor,
    required this.threeMonths,
    required this.topExpenses,
  });

  final String month;
  final String today;
  final String? firstTransactionDate;
  final StatisticsSelected selected;
  final int weekDivisor;
  final StatisticsThreeMonths threeMonths;
  final List<StatisticsTopExpense> topExpenses;

  factory TransactionStatistics.fromJson(Map<String, dynamic> json) {
    return TransactionStatistics(
      month: json['month'] as String,
      today: json['today'] as String,
      firstTransactionDate: json['firstTransactionDate'] as String?,
      selected: StatisticsSelected.fromJson(
        json['selected'] as Map<String, dynamic>,
      ),
      weekDivisor: (json['weekDivisor'] as num).toInt(),
      threeMonths: StatisticsThreeMonths.fromJson(
        json['threeMonths'] as Map<String, dynamic>,
      ),
      topExpenses: (json['topExpenses'] as List<dynamic>? ?? const [])
          .map((e) => StatisticsTopExpense.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'month': month,
        'today': today,
        'firstTransactionDate': firstTransactionDate,
        'selected': selected.toJson(),
        'weekDivisor': weekDivisor,
        'threeMonths': threeMonths.toJson(),
        'topExpenses': topExpenses.map((e) => e.toJson()).toList(),
      };
}

class StatisticsSelected {
  const StatisticsSelected({
    required this.from,
    required this.to,
    required this.totalIncome,
    required this.totalExpense,
  });

  final String from;
  final String to;
  final int totalIncome;
  final int totalExpense;

  factory StatisticsSelected.fromJson(Map<String, dynamic> json) {
    return StatisticsSelected(
      from: json['from'] as String,
      to: json['to'] as String,
      totalIncome: (json['totalIncome'] as num).toInt(),
      totalExpense: (json['totalExpense'] as num).toInt(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'from': from,
        'to': to,
        'totalIncome': totalIncome,
        'totalExpense': totalExpense,
      };
}

class StatisticsThreeMonths {
  const StatisticsThreeMonths({
    required this.from,
    required this.to,
    required this.totalIncome,
    required this.totalExpense,
    required this.divisor,
  });

  final String from;
  final String to;
  final int totalIncome;
  final int totalExpense;
  final int divisor;

  factory StatisticsThreeMonths.fromJson(Map<String, dynamic> json) {
    return StatisticsThreeMonths(
      from: json['from'] as String,
      to: json['to'] as String,
      totalIncome: (json['totalIncome'] as num).toInt(),
      totalExpense: (json['totalExpense'] as num).toInt(),
      divisor: (json['divisor'] as num).toInt(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'from': from,
        'to': to,
        'totalIncome': totalIncome,
        'totalExpense': totalExpense,
        'divisor': divisor,
      };
}

class StatisticsTopExpense {
  const StatisticsTopExpense({
    required this.id,
    required this.description,
    required this.amount,
    required this.date,
  });

  final String id;
  final String description;
  final int amount;
  final String date;

  factory StatisticsTopExpense.fromJson(Map<String, dynamic> json) {
    return StatisticsTopExpense(
      id: json['id'] as String,
      description: json['description'] as String,
      amount: (json['amount'] as num).toInt(),
      date: json['date'] as String,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'description': description,
        'amount': amount,
        'date': date,
      };
}
