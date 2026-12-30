class AppRelease {
  const AppRelease({
    required this.tagName,
    required this.version,
    required this.apkUrl,
    required this.apkSize,
    required this.isForce,
    this.body,
    this.htmlUrl,
  });

  final String tagName;
  final String version;
  final String? body;
  final String apkUrl;
  final int apkSize;
  final bool isForce;
  final String? htmlUrl;
}
