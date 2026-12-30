class ParsedVersion implements Comparable<ParsedVersion> {
  const ParsedVersion(this.major, this.minor, this.patch);

  final int major;
  final int minor;
  final int patch;

  /// Parse "1.2.3", "v1.2.3", "V1.2.3", "1.2.3+45". Build number (+...) diabaikan.
  /// Mengembalikan null jika format tidak valid.
  static ParsedVersion? parse(String? raw) {
    if (raw == null) return null;
    var value = raw.trim();
    if (value.isEmpty) return null;
    if (value.startsWith('v') || value.startsWith('V')) {
      value = value.substring(1);
    }
    final plusIndex = value.indexOf('+');
    if (plusIndex >= 0) {
      value = value.substring(0, plusIndex);
    }
    final parts = value.split('.');
    if (parts.length != 3) return null;
    final numbers = <int>[];
    for (final part in parts) {
      if (part.isEmpty || !RegExp(r'^\d+$').hasMatch(part)) return null;
      final n = int.tryParse(part);
      if (n == null || n < 0) return null;
      numbers.add(n);
    }
    return ParsedVersion(numbers[0], numbers[1], numbers[2]);
  }

  bool isNewerThan(ParsedVersion other) => compareTo(other) > 0;

  @override
  int compareTo(ParsedVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  @override
  String toString() => '$major.$minor.$patch';

  @override
  bool operator ==(Object other) {
    return other is ParsedVersion &&
        other.major == major &&
        other.minor == minor &&
        other.patch == patch;
  }

  @override
  int get hashCode => Object.hash(major, minor, patch);
}

bool isForceReleaseBody(String? body) {
  if (body == null) return false;
  return body.toUpperCase().contains('[FORCE]');
}
