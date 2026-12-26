class SavingsTarget {
  const SavingsTarget({
    required this.id,
    required this.name,
    required this.targetAmount,
    required this.savedAmount,
    required this.createdAt,
  });

  final String id;
  final String name;
  final int targetAmount;
  final int savedAmount;
  final DateTime createdAt;

  factory SavingsTarget.fromJson(Map<String, dynamic> json) => SavingsTarget(
        id: json['id'] as String,
        name: json['name'] as String,
        targetAmount: (json['targetAmount'] as num).toInt(),
        savedAmount: (json['savedAmount'] as num).toInt(),
        createdAt: DateTime.parse(json['createdAt'] as String),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'targetAmount': targetAmount,
        'savedAmount': savedAmount,
        'createdAt': createdAt.toIso8601String(),
      };

  SavingsTarget copyWith({
    String? name,
    int? targetAmount,
    int? savedAmount,
  }) =>
      SavingsTarget(
        id: id,
        name: name ?? this.name,
        targetAmount: targetAmount ?? this.targetAmount,
        savedAmount: savedAmount ?? this.savedAmount,
        createdAt: createdAt,
      );
}
