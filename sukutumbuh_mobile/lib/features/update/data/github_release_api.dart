import 'package:dio/dio.dart';

import '../models/app_release.dart';
import '../utils/version_utils.dart';

class ReleaseCheckResult {
  const ReleaseCheckResult._({this.release, this.errorType});

  const ReleaseCheckResult.update(AppRelease release)
    : this._(release: release);

  const ReleaseCheckResult.upToDate() : this._();

  const ReleaseCheckResult.notFound()
    : this._(errorType: ReleaseCheckError.notFound);

  const ReleaseCheckResult.rateLimited()
    : this._(errorType: ReleaseCheckError.rateLimited);

  const ReleaseCheckResult.failure()
    : this._(errorType: ReleaseCheckError.other);

  final AppRelease? release;
  final ReleaseCheckError? errorType;

  bool get hasUpdate => release != null;
}

enum ReleaseCheckError { notFound, rateLimited, other }

class GithubReleaseApi {
  GithubReleaseApi(this._dio);

  final Dio _dio;

  static const latestReleaseUrl =
      'https://api.github.com/repos/Athif24/SukuTumbuh/releases/latest';

  static Dio createDefaultDio() {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 30),
        headers: const {
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'SukuTumbuh',
        },
      ),
    );
  }

  Future<void> downloadApk({
    required String url,
    required String savePath,
    CancelToken? cancelToken,
    void Function(int received, int total)? onReceiveProgress,
  }) async {
    await _dio.download(
      url,
      savePath,
      cancelToken: cancelToken,
      onReceiveProgress: onReceiveProgress,
      options: Options(
        responseType: ResponseType.stream,
        followRedirects: true,
      ),
    );
  }

  Future<ReleaseCheckResult> fetchLatestRelease({
    required String installedVersion,
  }) async {
    final installed = ParsedVersion.parse(installedVersion);
    // Versi terpasang tidak valid: jangan paksa update, anggap tidak ada pembaruan.
    if (installed == null) return const ReleaseCheckResult.upToDate();

    final Response<dynamic> response;
    try {
      response = await _dio.get<dynamic>(latestReleaseUrl);
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 404) return const ReleaseCheckResult.notFound();
      if (status == 403 || status == 429) {
        return const ReleaseCheckResult.rateLimited();
      }
      return const ReleaseCheckResult.failure();
    } catch (_) {
      return const ReleaseCheckResult.failure();
    }

    final data = response.data;
    if (data is! Map) return const ReleaseCheckResult.upToDate();
    final map = Map<String, dynamic>.from(data);

    final tagName = map['tag_name'];
    if (tagName is! String) return const ReleaseCheckResult.upToDate();
    final remoteVersion = ParsedVersion.parse(tagName);
    if (remoteVersion == null) return const ReleaseCheckResult.upToDate();
    if (!remoteVersion.isNewerThan(installed)) {
      return const ReleaseCheckResult.upToDate();
    }

    final asset = _firstApkAsset(map['assets']);
    if (asset == null) return const ReleaseCheckResult.upToDate();

    final body = map['body'] is String ? map['body'] as String : null;
    final htmlUrl = map['html_url'] is String
        ? map['html_url'] as String
        : null;

    return ReleaseCheckResult.update(
      AppRelease(
        tagName: tagName,
        version: remoteVersion.toString(),
        body: body,
        apkUrl: asset.url,
        apkSize: asset.size,
        isForce: isForceReleaseBody(body),
        htmlUrl: htmlUrl,
      ),
    );
  }

  _ApkAsset? _firstApkAsset(dynamic assets) {
    if (assets is! List) return null;
    for (final item in assets) {
      if (item is! Map) continue;
      final name = item['name'];
      final url = item['browser_download_url'];
      final size = item['size'];
      if (name is! String || url is! String) continue;
      if (!name.toLowerCase().endsWith('.apk')) continue;
      final sizeInt = size is int ? size : int.tryParse('$size');
      if (sizeInt == null || sizeInt <= 0) continue;
      return _ApkAsset(url: url, size: sizeInt);
    }
    return null;
  }
}

class _ApkAsset {
  const _ApkAsset({required this.url, required this.size});
  final String url;
  final int size;
}
