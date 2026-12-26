import 'package:dio/dio.dart';

import '../../../core/network/backend_failure_from_dio.dart';
import '../models/profile.dart';

class ProfileApi {
  ProfileApi(this._dio);

  final Dio _dio;

  Future<Profile> getMe() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>('/me');
      return Profile.fromJson(response.data!);
    } on DioException catch (e) {
      throw backendFailureFromDio(e);
    }
  }

  Future<Profile> patchName(String name) async {
    try {
      final response = await _dio.patch<Map<String, dynamic>>(
        '/me',
        data: {'name': name},
      );
      return Profile.fromJson(response.data!);
    } on DioException catch (e) {
      throw backendFailureFromDio(e);
    }
  }

  Future<void> deleteMe() async {
    try {
      await _dio.delete<void>('/me');
    } on DioException catch (e) {
      throw backendFailureFromDio(e);
    }
  }
}
