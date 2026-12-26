import 'package:dio/dio.dart';

import '../../../core/network/backend_failure_from_dio.dart';
import '../models/savings_entry.dart';
import '../models/savings_entry_page.dart';
import '../models/savings_target.dart';

class SavingsApi {
  SavingsApi(this._dio);

  final Dio _dio;

  Future<List<SavingsTarget>> getTargets() async {
    try {
      final response =
          await _dio.get<Map<String, dynamic>>('/savings/targets');
      final items = (response.data!['items'] as List<dynamic>)
          .map((e) => SavingsTarget.fromJson(e as Map<String, dynamic>))
          .toList();
      return items;
    } on DioException catch (e) {
      throw backendFailureFromDio(e);
    }
  }

  Future<SavingsTarget> createTarget({
    required String name,
    required int targetAmount,
    String? id,
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/savings/targets',
        data: <String, dynamic>{
          'id': ?id,
          'name': name,
          'targetAmount': targetAmount,
        },
      );
      return SavingsTarget.fromJson(response.data!);
    } on DioException catch (e) {
      throw backendFailureFromDio(e);
    }
  }

  Future<SavingsTarget> updateTarget(
    String id, {
    String? name,
    int? targetAmount,
  }) async {
    try {
      final response = await _dio.patch<Map<String, dynamic>>(
        '/savings/targets/$id',
        data: <String, dynamic>{
          'name': ?name,
          'targetAmount': ?targetAmount,
        },
      );
      return SavingsTarget.fromJson(response.data!);
    } on DioException catch (e) {
      throw backendFailureFromDio(e);
    }
  }

  Future<void> deleteTarget(String id) async {
    try {
      await _dio.delete<void>('/savings/targets/$id');
    } on DioException catch (e) {
      throw backendFailureFromDio(e);
    }
  }

  Future<SavingsEntryPage> listEntries(
    String targetId, {
    int limit = 20,
    String? cursor,
  }) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/savings/targets/$targetId/entries',
        queryParameters: <String, dynamic>{
          'limit': limit,
          'cursor': ?cursor,
        },
      );
      return SavingsEntryPage.fromJson(response.data!);
    } on DioException catch (e) {
      throw backendFailureFromDio(e);
    }
  }

  Future<SavingsEntry> createEntry(
    String targetId, {
    required SavingsEntryType type,
    required int amount,
    required String note,
    required String date,
    String? id,
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/savings/targets/$targetId/entries',
        data: <String, dynamic>{
          'id': ?id,
          'type': type.apiValue,
          'amount': amount,
          'note': note,
          'date': date,
        },
      );
      return SavingsEntry.fromJson(response.data!);
    } on DioException catch (e) {
      throw backendFailureFromDio(e);
    }
  }

  Future<void> deleteEntry(String id) async {
    try {
      await _dio.delete<void>('/savings/entries/$id');
    } on DioException catch (e) {
      throw backendFailureFromDio(e);
    }
  }
}
