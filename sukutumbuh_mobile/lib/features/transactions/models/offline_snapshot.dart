import '../../savings/models/savings_entry_page.dart';
import '../../savings/models/savings_target.dart';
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
    this.savingsTargets,
    this.savingsEntryFirstPages,
    required this.cachedAt,
  });

  final TransactionSummary? summary;
  final List<TransactionItem>? recent;
  final TransactionPage? historyFirstPage;
  /// Salinan daftar target tabungan dari server.
  final List<SavingsTarget>? savingsTargets;
  /// Halaman pertama riwayat entri per target (halaman berikutnya butuh online).
  final Map<String, SavingsEntryPage>? savingsEntryFirstPages;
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
            'totalSavings': summary!.totalSavings,
            'balance': summary!.balance,
          },
        if (recent != null)
          'recent': recent!.map(_itemToJson).toList(),
        if (historyFirstPage != null)
          'historyFirstPage': <String, dynamic>{
            'items': historyFirstPage!.items.map(_itemToJson).toList(),
            'nextCursor': historyFirstPage!.nextCursor,
          },
        if (savingsTargets != null)
          'savingsTargets': savingsTargets!.map((e) => e.toJson()).toList(),
        if (savingsEntryFirstPages != null)
          'savingsEntryFirstPages': savingsEntryFirstPages!.map(
            (key, value) => MapEntry(key, value.toJson()),
          ),
        'cachedAt': cachedAt.toIso8601String(),
      };

  factory OfflineSnapshot.fromJson(Map<String, dynamic> json) {
    final rawSummary = json['summary'] as Map<String, dynamic>?;
    final rawRecent = json['recent'] as List<dynamic>?;
    final rawHistory = json['historyFirstPage'] as Map<String, dynamic>?;
    final rawSavingsTargets = json['savingsTargets'] as List<dynamic>?;
    final rawSavingsPages =
        json['savingsEntryFirstPages'] as Map<String, dynamic>?;
    // Cache lama tidak menyimpan totalSavings. Karena balance di cache
    // berasal dari server (income - expense - totalSavings), nilainya bisa
    // diturunkan kembali agar tabungan & saldo tersedia tidak bergeser.
    TransactionSummary? summary;
    if (rawSummary != null) {
      final parsed = Map<String, dynamic>.from(rawSummary);
      if (!parsed.containsKey('totalSavings')) {
        final income = (parsed['totalIncome'] as num).toInt();
        final expense = (parsed['totalExpense'] as num).toInt();
        final balance = (parsed['balance'] as num).toInt();
        parsed['totalSavings'] = income - expense - balance;
      }
      summary = TransactionSummary.fromJson(parsed);
    }
    return OfflineSnapshot(
      summary: summary,
      recent: rawRecent
          ?.map((e) => TransactionItem.fromJson(e as Map<String, dynamic>))
          .toList(),
      historyFirstPage:
          rawHistory == null ? null : TransactionPage.fromJson(rawHistory),
      savingsTargets: rawSavingsTargets
          ?.map((e) => SavingsTarget.fromJson(e as Map<String, dynamic>))
          .toList(),
      savingsEntryFirstPages: rawSavingsPages?.map(
        (key, value) => MapEntry(
          key,
          SavingsEntryPage.fromJson(value as Map<String, dynamic>),
        ),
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
