import 'package:dio/dio.dart';

abstract final class DioClient {
  static const String baseUrl = 'http://localhost:3000';

  static Dio create() => Dio(
        BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 10),
        ),
      );
}
