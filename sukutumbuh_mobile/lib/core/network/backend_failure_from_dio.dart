import 'package:dio/dio.dart';

import '../../features/auth/data/auth_gateway.dart';

/// Mengubah `DioException` menjadi [BackendFailure] sambil mempertahankan
/// `code` dan `error` dari body JSON backend bila ada.
BackendFailure backendFailureFromDio(DioException e) {
  final data = e.response?.data;
  if (data is Map<String, dynamic>) {
    return BackendFailure(
      e.response?.statusCode,
      data['code'] as String?,
      data['error'] as String?,
    );
  }
  return BackendFailure(e.response?.statusCode);
}
