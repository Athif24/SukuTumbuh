import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/core/network/backend_failure_from_dio.dart';
import 'package:sukutumbuh_mobile/features/auth/data/auth_gateway.dart';
import 'package:sukutumbuh_mobile/features/savings/models/queued_savings.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_entry.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_entry_page.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_target.dart';
import 'package:sukutumbuh_mobile/features/savings/utils/savings_format.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/offline_snapshot.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/queued_transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction_summary.dart';
import 'package:sukutumbuh_mobile/features/transactions/providers/transactions_providers.dart';

import 'fakes.dart';

void main() {
  group('summary & saldo tersedia', () {
    test('fromJson membaca totalSavings; JSON lama tetap default 0', () {
      final now = DateTime(2026, 12, 26);
      final summary = TransactionSummary.fromJson(<String, dynamic>{
        'totalIncome': 1000000,
        'totalExpense': 200000,
        'totalSavings': 150000,
        'balance': 650000,
      });
      expect(summary.totalSavings, 150000);
      expect(summary.balance, 650000);

      final legacy = TransactionSummary.fromJson(<String, dynamic>{
        'totalIncome': 1000000,
        'totalExpense': 200000,
        'balance': 800000,
      });
      expect(legacy.totalSavings, 0);
      expect(legacy.balance, 800000);
      expect(now, isNotNull);
    });

    test('effectiveSummary mengurangi tabungan dari saldo tersedia', () {
      final base = const TransactionSummary(
        totalIncome: 1000000,
        totalExpense: 200000,
        totalSavings: 100000,
        balance: 700000,
      );
      final txQueue = [
        QueuedTransaction(
          id: 'tx-1',
          accountUid: 'u1',
          type: TransactionType.income,
          amount: 50000,
          description: 'Bonus',
          date: '2026-12-26',
          status: QueueStatus.pending,
          attempted: false,
          revision: 1,
          createdAt: DateTime(2026, 12, 26),
          updatedAt: DateTime(2026, 12, 26),
        ),
      ];
      SavingsQueueItem item({
        required String id,
        required SavingsOperation operation,
        required int amount,
        required String type,
        QueueStatus status = QueueStatus.pending,
        bool serverConfirmed = false,
      }) =>
          SavingsQueueItem(
            id: id,
            accountUid: 'u1',
            operation: operation,
            targetId: 't-1',
            payload: {'amount': amount, 'type': type},
            status: status,
            attempted: false,
            serverConfirmed: serverConfirmed,
            revision: 1,
            seq: 1,
            createdAt: DateTime(2026, 12, 26),
            updatedAt: DateTime(2026, 12, 26),
          );

      final effective = effectiveSummary(
        base,
        txQueue,
        savingsQueue: [
          item(
              id: 's1',
              operation: SavingsOperation.createEntry,
              amount: 40000,
              type: 'deposit'),
          item(
              id: 's2',
              operation: SavingsOperation.createEntry,
              amount: 10000,
              type: 'withdraw'),
          item(
              id: 's3',
              operation: SavingsOperation.deleteEntry,
              amount: 30000,
              type: 'deposit'),
          // serverConfirmed sudah masuk di base → tidak dihitung ulang
          item(
              id: 's4',
              operation: SavingsOperation.createEntry,
              amount: 99999,
              type: 'deposit',
              serverConfirmed: true),
          // failed tidak dihitung
          item(
              id: 's5',
              operation: SavingsOperation.createEntry,
              amount: 88888,
              type: 'deposit',
              status: QueueStatus.failed),
          // pending_delete tidak dihitung
          item(
              id: 's6',
              operation: SavingsOperation.deleteEntry,
              amount: 77777,
              type: 'withdraw',
              status: QueueStatus.pendingDelete),
        ],
      );
      expect(effective.totalIncome, 1050000);
      expect(effective.totalSavings, 100000 + 40000 - 10000 - 30000);
      expect(effective.balance, 1050000 - 200000 - 100000);
    });
  });

  group('cache snapshot', () {
    test('round-trip bagian tabungan dan kompatibel dengan cache lama', () {
      final now = DateTime(2026, 12, 26, 10);
      final target = SavingsTarget(
        id: 't-1',
        name: 'Liburan',
        targetAmount: 500000,
        savedAmount: 125000,
        createdAt: now,
      );
      final entry = SavingsEntry(
        id: 'e-1',
        targetId: 't-1',
        type: SavingsEntryType.deposit,
        amount: 125000,
        note: 'Gajian',
        date: '2026-12-26',
        createdAt: now,
      );
      final snapshot = OfflineSnapshot(
        summary: const TransactionSummary(
          totalIncome: 1000,
          totalExpense: 0,
          totalSavings: 125000,
          balance: -124000,
        ),
        savingsTargets: [target],
        savingsEntryFirstPages: {
          't-1': SavingsEntryPage(items: [entry], nextCursor: 'cursor-1'),
        },
        cachedAt: now,
      );

      final restored = OfflineSnapshot.fromJson(
        snapshot.toJson()..remove('summary'),
      );
      expect(restored.summary, isNull);
      expect(restored.savingsTargets!.single.name, 'Liburan');
      expect(restored.savingsEntryFirstPages!['t-1']!.items.single.note,
          'Gajian');
      expect(restored.savingsEntryFirstPages!['t-1']!.nextCursor, 'cursor-1');
    });
  });

  group('kontrak API /savings (fake)', () {
    late FakeAuthGateway auth;
    late FakeSavingsApi api;

    setUp(() async {
      auth = FakeAuthGateway();
      api = FakeSavingsApi(auth);
      await auth.signInAs('u1');
    });

    tearDown(() => auth.dispose());

    test('idempotensi target & entry, 409 ID_CONFLICT, 404, dan cascade',
        () async {
      final target = await api.createTarget(
        name: 'Liburan',
        targetAmount: 500000,
        id: 'target-uuid-1',
      );
      expect(target.id, 'target-uuid-1');

      final replay = await api.createTarget(
        name: 'Diabaikan',
        targetAmount: 1,
        id: 'target-uuid-1',
      );
      expect(replay.name, 'Liburan');
      expect(replay.targetAmount, 500000);

      final entry = await api.createEntry(
        target.id,
        type: SavingsEntryType.deposit,
        amount: 200000,
        note: '',
        date: '2026-12-26',
        id: 'entry-uuid-1',
      );
      expect(entry.note, '');
      expect(api.savedAmountOf('u1', target.id), 200000);

      final replayEntry = await api.createEntry(
        target.id,
        type: SavingsEntryType.withdraw,
        amount: 99999,
        note: 'Diabaikan',
        date: '2026-12-26',
        id: 'entry-uuid-1',
      );
      expect(replayEntry.amount, 200000);
      expect(replayEntry.type, SavingsEntryType.deposit);

      await expectLater(
        () => api.createEntry(
          target.id,
          type: SavingsEntryType.withdraw,
          amount: 200001,
          note: '',
          date: '2026-12-26',
        ),
        throwsA(isA<BackendFailure>()
            .having((e) => e.statusCode, 'status', 409)
            .having((e) => e.errorCode, 'code', 'INSUFFICIENT_SAVINGS')),
      );

      await auth.signInAs('u2');
      final u2Target = await api.createTarget(
        name: 'Tabungan u2',
        targetAmount: 10000,
        id: 'target-uuid-u2',
      );
      await expectLater(
        () => api.createEntry(
          u2Target.id,
          type: SavingsEntryType.deposit,
          amount: 1000,
          note: '',
          date: '2026-12-26',
          id: 'entry-uuid-1',
        ),
        throwsA(isA<BackendFailure>()
            .having((e) => e.statusCode, 'status', 409)
            .having((e) => e.errorCode, 'code', 'ID_CONFLICT')),
      );
      await auth.signInAs('u1');

      await api.deleteTarget(target.id);
      expect(api.targetsOf('u1'), isEmpty);
      expect(api.entriesOf('u1', target.id), isEmpty);

      await expectLater(
        () => api.createEntry(
          target.id,
          type: SavingsEntryType.deposit,
          amount: 1000,
          note: '',
          date: '2026-12-26',
        ),
        throwsA(isA<BackendFailure>().having((e) => e.statusCode, 'status', 404)),
      );
    });

    test('halaman pertama & berikutnya, updateTarget, deleteEntry', () async {
      final target = await api.createTarget(name: 'Darurat', targetAmount: 100000);
      for (var i = 1; i <= 3; i++) {
        await api.createEntry(
          target.id,
          type: SavingsEntryType.deposit,
          amount: 10000 * i,
          note: 'Setor $i',
          date: '2026-12-2$i',
        );
      }
      final first = await api.listEntries(target.id, limit: 2);
      expect(first.items.map((e) => e.note).toList(), ['Setor 3', 'Setor 2']);
      expect(first.nextCursor, isNotNull);
      final second = await api
          .listEntries(target.id, limit: 2, cursor: first.nextCursor);
      expect(second.items.map((e) => e.note).toList(), ['Setor 1']);
      expect(second.nextCursor, isNull);

      final updated = await api.updateTarget(target.id, name: 'Darurat 2');
      expect(updated.name, 'Darurat 2');
      expect(updated.savedAmount, 60000);

      await api.deleteEntry(second.items.single.id);
      expect(api.savedAmountOf('u1', target.id), 50000);
    });

    test('backendFailureFromDio mempertahankan code & error', () {
      final request = RequestOptions(path: '/savings/targets/t/entries');
      final response = Response<Map<String, dynamic>>(
        requestOptions: request,
        statusCode: 409,
        data: <String, dynamic>{
          'error': 'Insufficient savings balance',
          'code': 'INSUFFICIENT_SAVINGS',
        },
      );
      final failure = backendFailureFromDio(
        DioException(
          requestOptions: request,
          response: response,
          type: DioExceptionType.badResponse,
        ),
      );
      expect(failure.statusCode, 409);
      expect(failure.errorCode, 'INSUFFICIENT_SAVINGS');
      expect(savingsErrorMessage(failure), contains('tidak cukup'));
    });
  });

  group('format & validasi', () {
    test('pesan offline tabungan membedakan mutasi server & gagal memuat', () {
      expect(
        savingsErrorMessage(const OfflineSavingsMutationFailure()),
        'Ubah/hapus target atau setoran yang sudah tersimpan di server '
            'membutuhkan koneksi internet',
      );
      expect(
        savingsErrorMessage(const BackendFailure(null)),
        'Tidak ada koneksi internet. Coba lagi saat online.',
      );
      expect(savingsErrorMessage(null), 'Terjadi kesalahan. Coba lagi.');
    });

    test('rupiah, persen, progres, sisa', () {
      expect(formatRupiah(1250000), 'Rp1.250.000');
      expect(formatRupiah(-50000), '-Rp50.000');
      expect(savingsPercent(125000, 500000), 25);
      expect(savingsPercent(600000, 500000), 120);
      expect(savingsProgress(600000, 500000), 1.0);
      expect(savingsRemaining(600000, 500000), -100000);
      expect(validateSavingsTargetName('  '), isNotNull);
      expect(validateSavingsTargetName('Liburan'), isNull);
      expect(parseSavingsAmount('Rp 25.000'), 25000);
      expect(parseSavingsAmount('0'), isNull);
      expect(validateSavingsNote('a' * 101), isNotNull);
    });
  });
}
