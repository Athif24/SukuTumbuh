import '../models/transaction.dart';
import '../models/transaction_page.dart';
import '../models/transaction_summary.dart';

/// Salinan data terakhir dari server untuk satu akun: ringkasan, catatan
/// terbaru Beranda, dan halaman pertama Riwayat (filter "Semua").
class OfflineSnapshot {
  const OfflineSnapshot({
    required this.summary,
    required this.recent,
    required this.historyFirstPage,
    required this.cachedAt,
  });

  final TransactionSummary summary;
  final List<TransactionItem> recent;
  final TransactionPage historyFirstPage;
  final DateTime cachedAt;

  static final empty = OfflineSnapshot(
    summary: TransactionSummary.zero,
    recent: <TransactionItem>[],
    historyFirstPage:
        const TransactionPage(items: <TransactionItem>[], nextCursor: null),
    cachedAt: DateTime.fromMillisecondsSinceEpoch(0),
  );

  bool get isEmpty => cachedAt.millisecondsSinceEpoch == 0;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'summary': <String, dynamic>{
          'totalIncome': summary.totalIncome,
          'totalExpense': summary.totalExpense,
          'balance': summary.balance,
        },
        'recent': recent.map((e) => _itemToJson(e)).toList(),
        'historyFirstPage': <String, dynamic>{
          'items': historyFirstPage.items.map((e) => _itemToJson(e)).toList(),
          'nextCursor': historyFirstPage.nextCursor,
        },
        'cachedAt': cachedAt.toIso8601String(),
      };

  factory OfflineSnapshot.fromJson(Map<String, dynamic> json) {
    return OfflineSnapshot(
      summary: TransactionSummary.fromJson(
        (json['summary'] as Map<String, dynamic>?) ??
            <String, dynamic>{
              'totalIncome': 0,
              'totalExpense': 0,
              'balance': 0,
            },
      ),
      recent: ((json['recent'] as List<dynamic>?) ?? const [])
          .map((e) => TransactionItem.fromJson(e as Map<String, dynamic>))
          .toList(),
      historyFirstPage: TransactionPage.fromJson(
        (json['historyFirstPage'] as Map<String, dynamic>?) ??
            <String, dynamic>{'items': <dynamic>[]},
      ),
      cachedAt: DateTime.parse(json['cachedAt'] as String),
    );
  }

  static Map<String, dynamic> _itemToJson(TransactionItem item) =>
      <String, dynamic>{
        'id': item.id,
        'type': item.type.apiValue,
        'amount': item.amount,
        'description': item.description,
        'date': item.date,
        'createdAt': item.createdAt.toIso8601String(),
      };
}
