import 'savings_entry.dart';

class SavingsEntryPage {
  const SavingsEntryPage({
    required this.items,
    this.nextCursor,
  });

  final List<SavingsEntry> items;
  final String? nextCursor;

  factory SavingsEntryPage.fromJson(Map<String, dynamic> json) =>
      SavingsEntryPage(
        items: (json['items'] as List<dynamic>)
            .map((e) => SavingsEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
        nextCursor: json['nextCursor'] as String?,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'items': items.map((e) => e.toJson()).toList(),
        'nextCursor': nextCursor,
      };
}
