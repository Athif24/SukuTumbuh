import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/features/update/data/github_release_api.dart';

void main() {
  group('GithubReleaseApi.fetchLatestRelease', () {
    test(
      'mengembalikan update saat tag lebih baru dan ada asset apk',
      () async {
        final api = GithubReleaseApi(
          _fakeDio({
            'tag_name': 'v1.2.0',
            'body': 'Catatan rilis',
            'assets': [
              {
                'name': 'app-release.apk',
                'browser_download_url': 'https://example.com/app-release.apk',
                'size': 12345,
              },
            ],
          }),
        );

        final result = await api.fetchLatestRelease(installedVersion: '1.0.0');

        expect(result.hasUpdate, isTrue);
        expect(result.release, isNotNull);
        expect(result.release!.version, '1.2.0');
        expect(result.release!.tagName, 'v1.2.0');
        expect(result.release!.apkUrl, 'https://example.com/app-release.apk');
        expect(result.release!.apkSize, 12345);
        expect(result.release!.body, 'Catatan rilis');
        expect(result.release!.isForce, isFalse);
      },
    );

    test('mendeteksi [FORCE] case-insensitive dan body null aman', () async {
      final api = GithubReleaseApi(
        _fakeDio({
          'tag_name': 'v1.0.1',
          'body': 'Harap update [fOrCe] sekarang',
          'assets': [
            {
              'name': 'SukuTumbuh.apk',
              'browser_download_url': 'https://example.com/a.apk',
              'size': 10,
            },
          ],
        }),
      );
      final forced = await api.fetchLatestRelease(installedVersion: '1.0.0');
      expect(forced.hasUpdate, isTrue);
      expect(forced.release!.isForce, isTrue);

      final apiNullBody = GithubReleaseApi(
        _fakeDio({
          'tag_name': 'v1.0.1',
          'body': null,
          'assets': [
            {
              'name': 'app.apk',
              'browser_download_url': 'https://example.com/a.apk',
              'size': 10,
            },
          ],
        }),
      );
      final noBody = await apiNullBody.fetchLatestRelease(
        installedVersion: '1.0.0',
      );
      expect(noBody.hasUpdate, isTrue);
      expect(noBody.release!.isForce, isFalse);
      expect(noBody.release!.body, isNull);
    });

    test('memilih asset apk pertama yang valid', () async {
      final api = GithubReleaseApi(
        _fakeDio({
          'tag_name': 'v1.0.1',
          'body': '',
          'assets': [
            {
              'name': 'notes.txt',
              'browser_download_url': 'https://example.com/n.txt',
              'size': 1,
            },
            {
              'name': 'app-debug.APK',
              'browser_download_url': 'https://example.com/debug.apk',
              'size': 99,
            },
            {
              'name': 'app-release.apk',
              'browser_download_url': 'https://example.com/release.apk',
              'size': 88,
            },
          ],
        }),
      );

      final result = await api.fetchLatestRelease(installedVersion: '1.0.0');
      expect(result.hasUpdate, isTrue);
      expect(result.release!.apkUrl, 'https://example.com/debug.apk');
      expect(result.release!.apkSize, 99);
    });

    test(
      'tag tidak valid / tanpa apk / tidak lebih baru => tidak ada pembaruan',
      () async {
        final invalidTag = GithubReleaseApi(
          _fakeDio({
            'tag_name': 'release-candidate',
            'body': '',
            'assets': [
              {
                'name': 'app.apk',
                'browser_download_url': 'https://example.com/a.apk',
                'size': 1,
              },
            ],
          }),
        );
        expect(
          (await invalidTag.fetchLatestRelease(
            installedVersion: '1.0.0',
          )).hasUpdate,
          isFalse,
        );

        final noApk = GithubReleaseApi(
          _fakeDio({
            'tag_name': 'v1.0.1',
            'body': '',
            'assets': [
              {
                'name': 'app.aab',
                'browser_download_url': 'https://example.com/a.aab',
                'size': 1,
              },
            ],
          }),
        );
        expect(
          (await noApk.fetchLatestRelease(installedVersion: '1.0.0')).hasUpdate,
          isFalse,
        );

        final notNewer = GithubReleaseApi(
          _fakeDio({
            'tag_name': 'v1.0.0',
            'body': '',
            'assets': [
              {
                'name': 'app.apk',
                'browser_download_url': 'https://example.com/a.apk',
                'size': 1,
              },
            ],
          }),
        );
        expect(
          (await notNewer.fetchLatestRelease(
            installedVersion: '1.0.0',
          )).hasUpdate,
          isFalse,
        );
      },
    );

    test(
      '404 => notFound, 403/429 => rateLimited, error lain => failure',
      () async {
        final notFound = GithubReleaseApi(_dioWithStatus(404));
        final notFoundResult = await notFound.fetchLatestRelease(
          installedVersion: '1.0.0',
        );
        expect(notFoundResult.hasUpdate, isFalse);
        expect(notFoundResult.errorType, ReleaseCheckError.notFound);

        final rateLimited = GithubReleaseApi(_dioWithStatus(403));
        expect(
          (await rateLimited.fetchLatestRelease(
            installedVersion: '1.0.0',
          )).errorType,
          ReleaseCheckError.rateLimited,
        );

        final rateLimited429 = GithubReleaseApi(_dioWithStatus(429));
        expect(
          (await rateLimited429.fetchLatestRelease(
            installedVersion: '1.0.0',
          )).errorType,
          ReleaseCheckError.rateLimited,
        );

        final failure = GithubReleaseApi(_dioWithStatus(500));
        expect(
          (await failure.fetchLatestRelease(
            installedVersion: '1.0.0',
          )).errorType,
          ReleaseCheckError.other,
        );
      },
    );
  });
}

Dio _fakeDio(Map<String, dynamic> data) {
  final dio = Dio();
  dio.httpClientAdapter = _FakeAdapter((options) {
    return ResponseBody.fromString(
      _jsonEncode(data),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  });
  return dio;
}

Dio _dioWithStatus(int status) {
  final dio = Dio();
  dio.httpClientAdapter = _FakeAdapter((options) {
    return ResponseBody.fromString(
      '{"message":"err"}',
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  });
  return dio;
}

String _jsonEncode(Map<String, dynamic> data) {
  return _encode(data);
}

String _encode(dynamic value) {
  if (value == null) return 'null';
  if (value is String) return '"${value.replaceAll('"', '\\"')}"';
  if (value is num || value is bool) return value.toString();
  if (value is List) return '[${value.map(_encode).join(',')}]';
  if (value is Map) {
    final entries = value.entries
        .map((e) => '"${e.key}":${_encode(e.value)}')
        .join(',');
    return '{$entries}';
  }
  return '"$value"';
}

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this._handler);
  final ResponseBody Function(RequestOptions options) _handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return _handler(options);
  }

  @override
  void close({bool force = false}) {}
}
