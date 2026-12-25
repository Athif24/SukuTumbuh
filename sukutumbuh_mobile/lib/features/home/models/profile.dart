class Profile {
  const Profile({
    required this.firebaseUid,
    required this.email,
    required this.name,
    required this.createdAt,
  });

  final String firebaseUid;
  final String? email;
  final String? name;
  final DateTime createdAt;

  factory Profile.fromJson(Map<String, dynamic> json) {
    return Profile(
      firebaseUid: json['firebaseUid'] as String,
      email: json['email'] as String?,
      name: json['name'] as String?,
      createdAt: DateTime.parse(json['createdAt'] as String),
    );
  }

  String get greetingName {
    final trimmed = name?.trim() ?? '';
    return trimmed.isEmpty ? 'Pengguna' : trimmed;
  }
}
