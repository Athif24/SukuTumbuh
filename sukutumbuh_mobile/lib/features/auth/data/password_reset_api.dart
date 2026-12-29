import 'package:dio/dio.dart';

import '../../../core/network/backend_failure_from_dio.dart';

/// Pengiriman email lupa sandi ke backend (bukan FirebaseAuth SDK),
/// agar pengiriman Gmail SMTP & rate limit dikendalikan di server.
class PasswordResetApi {
  PasswordResetApi(this._dio);

  final Dio _dio;

  Future<void> sendPasswordResetEmail(String email) async {
    try {
      await _dio.post<void>(
        '/api/auth/forgot-password',
        data: {'email': email.trim()},
        options: Options(
          connectTimeout: const Duration(seconds: 30),
          sendTimeout: const Duration(seconds: 30),
          receiveTimeout: const Duration(seconds: 30),
        ),
      );
    } on DioException catch (e) {
      throw backendFailureFromDio(e);
    }
  }
}
