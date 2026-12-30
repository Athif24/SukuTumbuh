import 'package:package_info_plus/package_info_plus.dart';

class AppVersionInfo {
  const AppVersionInfo({required this.version, required this.buildNumber});

  final String version;
  final String buildNumber;
}

abstract class AppVersionInfoReader {
  Future<AppVersionInfo> read();
}

class PackageInfoAppVersionInfoReader implements AppVersionInfoReader {
  const PackageInfoAppVersionInfoReader();

  @override
  Future<AppVersionInfo> read() async {
    final info = await PackageInfo.fromPlatform();
    return AppVersionInfo(version: info.version, buildNumber: info.buildNumber);
  }
}
