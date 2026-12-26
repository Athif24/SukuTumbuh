import 'transaction.dart';

class TransactionPage {
  const TransactionPage({
    required this.items,
    required this.nextCursor,
  });

  final List<TransactionItem> items;
  final String? nextCursor;

  factory TransactionPage.fromJson(Map<String, dynamic> json) {
    final rawItems = (json['items'] as List<dynamic>? ?? const []);
    return TransactionPage(
      items: rawItems
          .map((e) => TransactionItem.fromJson(e as Map<String, dynamic>))
          .toList(),
      nextCursor: json['nextCursor'] as String?,
    );
  }
}
