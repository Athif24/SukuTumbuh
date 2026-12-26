import '../models/transaction.dart';
import '../models/transaction_page.dart';
import '../models/transaction_summary.dart';

/// Salinan data terakhir dari server untuk satu akun. Setiap bagian boleh
/// belum ada bila bagian tersebut belum pernah berhasil dimuat; sinkronisasi
/// penuh menulis ketiganya sekaligus dalam satu transaksi DB.
class OfflineSnapshot {
  const OfflineSnapshot({
    this.summary,
    this.recent,
    this.historyFirstPage,
    required this.cachedAt,
  });

  final TransactionSummary? summary;
  final List<TransactionItem>? recent;
  final TransactionPage? historyFirstPage;
  final DateTime cachedAt;

  static final empty = OfflineSnapshot(
    cachedAt: DateTime.fromMillisecondsSinceEpoch(0),
  );

  bool get isEmpty => cachedAt.millisecondsSinceEpoch == 0;

  Map<String, dynamic> toJson() => <String, dynamic>{
        if (summary != null)
          'summary': <String, dynamic>{
            'totalIncome': summary!.totalIncome,
            'totalExpense': summary!.totalExpense,
            'balance': summary!.balance,
          },
        if (recent != null)
          'recent': recent!.map(_itemToJson).toList(),
        if (historyFirstPage != null)
          'historyFirstPage': <String, dynamic>{
            'items': historyFirstPage!.items.map(_itemToJson).toList(),
            'nextCursor': historyFirstPage!.nextCursor,
          },
        'cachedAt': cachedAt.toIso8601String(),
      };

  factory OfflineSnapshot.fromJson(Map<String, dynamic> json) {
    final rawSummary = json['summary'] as Map<String, dynamic>?;
    final rawRecent = json['recent'] as List<dynamic>?;
    final rawHistory = json['historyFirstPage'] as Map<String, dynamic>?;
    return OfflineSnapshot(
      summary: rawSummary == null
          ? null
          : TransactionSummary.fromJson(rawSummary),
      recent: rawRecent
          ?.map((e) => TransactionItem.fromJson(e as Map<String, dynamic>))
          .toList(),
      historyFirstPage:
          rawHistory == null ? null : TransactionPage.fromJson(rawHistory),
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
