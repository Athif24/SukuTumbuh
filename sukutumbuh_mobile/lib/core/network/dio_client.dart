import 'package:dio/dio.dart';

import '../../features/auth/data/auth_gateway.dart';

abstract final class DioClient {
  static String get baseUrl => const String.fromEnvironment(
        'API_BASE_URL',
        defaultValue: 'https://suku-tumbuh.vercel.app',
      );

  static Dio create(AuthGateway auth) {
    final dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
      ),
    );

    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          try {
            final token = await auth.currentUser?.getIdToken();
            if (token != null && token.isNotEmpty) {
              options.headers['Authorization'] = 'Bearer $token';
            }
          } catch (error) {
            // Firebase gagal mengambil token saat offline: perlakukan sebagai
            // error jaringan (statusCode == null → coba lagi), bukan "Gagal".
            handler.reject(
              DioException(
                requestOptions: options,
                error: error,
                type: DioExceptionType.connectionError,
              ),
            );
            return;
          }
          handler.next(options);
        },
      ),
    );

    return dio;
  }
}
