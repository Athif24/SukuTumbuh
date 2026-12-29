import 'package:dio/dio.dart';

import '../../features/auth/data/auth_gateway.dart';

/// Mengubah `DioException` menjadi [BackendFailure] sambil mempertahankan
/// `code` dan `error` dari body JSON backend bila ada.
BackendFailure backendFailureFromDio(DioException e) {
  final data = e.response?.data;
  if (data is Map<String, dynamic>) {
    final retryAfter = data['retryAfter'];
    return BackendFailure(
      e.response?.statusCode,
      data['code'] as String?,
      data['error'] as String?,
      retryAfter is num ? retryAfter.toInt() : null,
    );
  }
  return BackendFailure(e.response?.statusCode);
}
