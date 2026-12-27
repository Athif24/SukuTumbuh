import 'package:dio/dio.dart';

import '../../../core/network/backend_failure_from_dio.dart';
import '../../statistics/models/transaction_statistics.dart';
import '../models/transaction.dart';
import '../models/transaction_page.dart';
import '../models/transaction_summary.dart';

class TransactionsApi {
  TransactionsApi(this._dio);

  final Dio _dio;

  Future<TransactionSummary> getSummary() async {
    try {
      final response = await _dio.get<Map<String, dynamic>>('/transactions/summary');
      return TransactionSummary.fromJson(response.data!);
    } on DioException catch (e) {
      throw backendFailureFromDio(e);
    }
  }

  Future<TransactionPage> listTransactions({
    TransactionType? type,
    int limit = 20,
    String? cursor,
  }) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/transactions',
        queryParameters: <String, dynamic>{
          'type': ?type?.apiValue,
          'limit': limit,
          'cursor': ?cursor,
        },
      );
      return TransactionPage.fromJson(response.data!);
    } on DioException catch (e) {
      throw backendFailureFromDio(e);
    }
  }

  Future<TransactionItem> createTransaction({
    required TransactionType type,
    required int amount,
    required String description,
    required String date,
    String? id,
  }) async {
    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/transactions',
        data: <String, dynamic>{
          'id': ?id,
          'type': type.apiValue,
          'amount': amount,
          'description': description,
          'date': date,
        },
      );
      return TransactionItem.fromJson(response.data!);
    } on DioException catch (e) {
      throw backendFailureFromDio(e);
    }
  }

  Future<TransactionItem> updateTransaction({
    required String id,
    TransactionType? type,
    int? amount,
    String? description,
    String? date,
  }) async {
    try {
      final response = await _dio.patch<Map<String, dynamic>>(
        '/transactions/$id',
        data: <String, dynamic>{
          'type': ?type?.apiValue,
          'amount': ?amount,
          'description': ?description,
          'date': ?date,
        },
      );
      return TransactionItem.fromJson(response.data!);
    } on DioException catch (e) {
      throw backendFailureFromDio(e);
    }
  }

  Future<void> deleteTransaction(String id) async {
    try {
      await _dio.delete<void>('/transactions/$id');
    } on DioException catch (e) {
      throw backendFailureFromDio(e);
    }
  }

  Future<TransactionStatistics> getStatistics({
    required String month,
    required String today,
  }) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/transactions/statistics',
        queryParameters: <String, dynamic>{
          'month': month,
          'today': today,
        },
      );
      return TransactionStatistics.fromJson(response.data!);
    } on DioException catch (e) {
      throw backendFailureFromDio(e);
    }
  }
}
