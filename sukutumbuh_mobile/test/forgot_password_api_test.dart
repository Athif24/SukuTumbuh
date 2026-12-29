import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/core/network/backend_failure_from_dio.dart';
import 'package:sukutumbuh_mobile/features/auth/data/auth_gateway.dart';
import 'package:sukutumbuh_mobile/features/auth/data/password_reset_api.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.statusCode, this.body, {this.exception});

  final int statusCode;
  final String body;
  final DioException? exception;
  RequestOptions? lastOptions;
  String? lastRequestBody;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastOptions = options;
    if (requestStream != null) {
      final bytes = await requestStream.expand((chunk) => chunk).toList();
      lastRequestBody = utf8.decode(bytes);
    }
    if (exception != null) throw exception!;
    return ResponseBody.fromString(
      body,
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Dio _dioWith(_FakeAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: 'https://contoh.invalid'));
  dio.httpClientAdapter = adapter;
  return dio;
}

void main() {
  group('PasswordResetApi — POST /api/auth/forgot-password', () {
    test('mengirim email ter-trim ke endpoint benar dengan timeout 30 detik',
        () async {
      final adapter = _FakeAdapter(
        200,
        jsonEncode({
          'message': 'pesan bebas dari server yang harus diabaikan UI',
        }),
      );
      final api = PasswordResetApi(_dioWith(adapter));

      await api.sendPasswordResetEmail('  User@Example.COM  ');

      expect(adapter.lastOptions?.method, 'POST');
      expect(adapter.lastOptions?.path, '/api/auth/forgot-password');
      expect(
        jsonDecode(adapter.lastRequestBody!) as Map<String, dynamic>,
        {'email': 'User@Example.COM'},
      );
      expect(adapter.lastOptions?.connectTimeout, const Duration(seconds: 30));
      expect(adapter.lastOptions?.sendTimeout, const Duration(seconds: 30));
      expect(adapter.lastOptions?.receiveTimeout, const Duration(seconds: 30));
    });

    test('429 mempertahankan retryAfter di BackendFailure', () async {
      final adapter = _FakeAdapter(
        429,
        jsonEncode({
          'error': 'Terlalu banyak permintaan. Silakan coba lagi nanti.',
          'retryAfter': 42,
        }),
      );
      final api = PasswordResetApi(_dioWith(adapter));

      await expectLater(
        api.sendPasswordResetEmail('andi@example.com'),
        throwsA(
          isA<BackendFailure>()
              .having((e) => e.statusCode, 'statusCode', 429)
              .having((e) => e.retryAfter, 'retryAfter', 42)
              .having(
                (e) => e.errorMessage,
                'errorMessage',
                'Terlalu banyak permintaan. Silakan coba lagi nanti.',
              ),
        ),
      );
    });

    test('400 & 500 dipetakan ke BackendFailure tanpa retryAfter', () async {
      for (final entry in {
        400: 'Invalid email or request body',
        500: 'Internal Server Error',
      }.entries) {
        final adapter = _FakeAdapter(
          entry.key,
          jsonEncode({'error': entry.value}),
        );
        final api = PasswordResetApi(_dioWith(adapter));

        await expectLater(
          api.sendPasswordResetEmail('andi@example.com'),
          throwsA(
            isA<BackendFailure>()
                .having((e) => e.statusCode, 'statusCode', entry.key)
                .having((e) => e.errorMessage, 'errorMessage', entry.value)
                .having((e) => e.retryAfter, 'retryAfter', isNull),
          ),
        );
      }
    });

    test('backendFailureFromDio mempertahankan errorCode & retryAfter', () {
      final dio = _dioWith(_FakeAdapter(200, '{}'));
      final exception = DioException(
        requestOptions: RequestOptions(path: '/x'),
        response: Response(
          requestOptions: RequestOptions(path: '/x'),
          statusCode: 429,
          data: <String, dynamic>{
            'error': 'Conflict',
            'code': 'ID_CONFLICT',
            'retryAfter': 12,
          },
        ),
      );

      final failure = backendFailureFromDio(exception);
      expect(failure.statusCode, 429);
      expect(failure.errorCode, 'ID_CONFLICT');
      expect(failure.errorMessage, 'Conflict');
      expect(failure.retryAfter, 12);
      dio.close();
    });

    test('kegagalan jaringan dipetakan ke BackendFailure(null)', () async {
      final adapter = _FakeAdapter(
        0,
        '',
        exception: DioExceptionType.connectionError.toException(
          RequestOptions(path: '/api/auth/forgot-password'),
        ),
      );
      final api = PasswordResetApi(_dioWith(adapter));

      await expectLater(
        api.sendPasswordResetEmail('andi@example.com'),
        throwsA(
          isA<BackendFailure>()
              .having((e) => e.statusCode, 'statusCode', isNull)
              .having((e) => e.retryAfter, 'retryAfter', isNull),
        ),
      );
    });
  });
}

extension on DioExceptionType {
  DioException toException(RequestOptions options) => DioException(
        requestOptions: options,
        type: this,
      );
}
