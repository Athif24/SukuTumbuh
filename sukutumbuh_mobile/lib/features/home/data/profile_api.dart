import 'package:dio/dio.dart';

import '../models/profile.dart';
import '../../auth/data/auth_gateway.dart';

class ProfileApi {
  ProfileApi(this._dio);

  final Dio _dio;

  Future<Profile> getMe() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>('/me');
      return Profile.fromJson(response.data!);
    } on DioException catch (e) {
      throw BackendFailure(e.response?.statusCode);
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
      throw BackendFailure(e.response?.statusCode);
    }
  }

  Future<void> deleteMe() async {
    try {
      await _dio.delete<void>('/me');
    } on DioException catch (e) {
      throw BackendFailure(e.response?.statusCode);
    }
  }
}
