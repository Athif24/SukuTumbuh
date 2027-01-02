import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/core/offline/offline_providers.dart';
import 'package:sukutumbuh_mobile/features/auth/data/auth_gateway.dart';
import 'package:sukutumbuh_mobile/features/auth/providers/auth_providers.dart';
import 'package:sukutumbuh_mobile/features/savings/models/queued_savings.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_entry.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_entry_page.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/offline_snapshot.dart';
import 'package:sukutumbuh_mobile/features/savings/providers/savings_providers.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_target.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/queued_transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction_summary.dart';
import 'package:sukutumbuh_mobile/features/transactions/providers/offline_sync_controller.dart';
import 'package:sukutumbuh_mobile/features/transactions/providers/transactions_providers.dart';

import 'fakes.dart';

final _refProvider = Provider<Ref>((ref) => ref);

const String uidA = 'uid-A';

class _Harness {
  _Harness({bool connected = true}) {
    auth = FakeAuthGateway();
    api = FakeSavingsApi(auth);
    txApi = FakeTransactionsApi(auth);
    store = FakeOfflineStore();
    connectivity = FakeConnectivityGateway(connected: connected);
    container = ProviderContainer(
      overrides: [
        authGatewayProvider.overrideWithValue(auth),
        savingsApiProvider.overrideWithValue(api),
        transactionsApiProvider.overrideWithValue(txApi),
        offlineStoreProvider.overrideWithValue(store),
        connectivityGatewayProvider.overrideWithValue(connectivity),
      ],
    );
    container.read(offlineSyncControllerProvider);
    container.read(offlineSyncControllerProvider.notifier);
  }

  late final FakeAuthGateway auth;
  late final FakeSavingsApi api;
  late final FakeTransactionsApi txApi;
  late final FakeOfflineStore store;
  late final FakeConnectivityGateway connectivity;
  late final ProviderContainer container;

  Future<void> flush() async {
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> dispose() async {
    connectivity.dispose();
    container.dispose();
    auth.dispose();
    await Future<void>.delayed(Duration.zero);
  }
}

SavingsQueueItem queuedSavings(
  String id, {
  SavingsOperation operation = SavingsOperation.createEntry,
  String? targetId,
  Map<String, dynamic>? payload,
  QueueStatus status = QueueStatus.pending,
  bool attempted = false,
  bool serverConfirmed = false,
  SavingsFailureCode? failureCode,
  int seq = 1,
  int revision = 1,
}) {
  final now = DateTime(2026, 12, 26, 10);
  return SavingsQueueItem(
    id: id,
    accountUid: uidA,
    operation: operation,
    targetId: targetId ?? id,
    payload: payload ?? <String, dynamic>{},
    status: status,
    attempted: attempted,
    serverConfirmed: serverConfirmed,
    failureCode: failureCode,
    revision: revision,
    seq: seq,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  late _Harness h;

  setUp(() => h = _Harness());
  tearDown(() => h.dispose());

  Future<void> signIn() async {
    await h.auth.signInAs(uidA);
    await h.flush();
  }

  Future<void> goOnline() async {
    h.connectivity.setConnected(true);
    await h.flush();
  }

  void goOffline() => h.connectivity.setConnected(false);

  group('Antrean tabungan offline & sinkronisasi', () {
    test('Buat target, setor, tarik offline → antrean & saldo sementara, '
        'koneksi pulih mengirim berurutan tanpa dobel', () async {
      await signIn();
      goOffline();
      await h.flush();

      final targetId = await h.container
          .read(savingsQueueControllerProvider.notifier)
          .createTarget(name: 'Liburan', targetAmount: 500000);
      await h.container.read(savingsQueueControllerProvider.notifier).createEntry(
            targetId: targetId,
            type: SavingsEntryType.deposit,
            amount: 200000,
            note: 'Gajian',
            date: '2026-12-26',
          );
      await h.container.read(savingsQueueControllerProvider.notifier).createEntry(
            targetId: targetId,
            type: SavingsEntryType.withdraw,
            amount: 50000,
            note: 'Tiket',
            date: '2026-12-26',
          );

      final queue = await h.store.readSavingsQueue(uidA);
      expect(queue, hasLength(3));
      expect(queue.map((e) => e.operation).toList(), [
        SavingsOperation.createTarget,
        SavingsOperation.createEntry,
        SavingsOperation.createEntry,
      ]);
      expect(queue.every((e) => e.status == QueueStatus.pending), isTrue);
      expect(h.api.calls, isEmpty);

      final base = const TransactionSummary(
        totalIncome: 1000000,
        totalExpense: 0,
        totalSavings: 0,
        balance: 1000000,
      );
      final effective = effectiveSummary(base, const [], savingsQueue: queue);
      expect(effective.totalSavings, 150000);
      expect(effective.balance, 850000);
      expect(await h.store.pendingCount(uidA), 3);

      h.txApi.totalSavings = 0;
      await goOnline();

      expect(
        h.api.calls.where((c) => c == 'POST /savings/targets'),
        hasLength(1),
      );
      expect(
        h.api.calls.where((c) => c == 'POST /savings/targets/$targetId/entries'),
        hasLength(2),
      );
      expect(await h.store.readSavingsQueue(uidA), isEmpty);
      expect(h.api.targetsOf(uidA).single.savedAmount, 150000);

      final snapshot = await h.store.readSnapshot(uidA);
      expect(snapshot!.savingsTargets!.single.name, 'Liburan');
      expect(snapshot.savingsTargets!.single.savedAmount, 150000);
      expect(snapshot.savingsEntryFirstPages![targetId]!.items, hasLength(2));
    });

    test('POST entry 404 karena target masih di antrean → tunggu, lalu '
        'terkirim otomatis setelah target sukses', () async {
      await signIn();
      goOffline();
      await h.flush();

      // Sengaja entry lebih dulu (seq 1) daripada target (seq 2).
      await h.store.enqueueSavings(
        uid: uidA,
        id: 'entry-1',
        operation: SavingsOperation.createEntry,
        targetId: 'target-1',
        entryId: 'entry-1',
        payload: <String, dynamic>{
          'type': 'deposit',
          'amount': 10000,
          'note': '',
          'date': '2026-12-26',
        },
        now: DateTime(2026, 12, 26),
      );
      await h.store.enqueueSavings(
        uid: uidA,
        id: 'target-1',
        operation: SavingsOperation.createTarget,
        targetId: 'target-1',
        payload: <String, dynamic>{'name': 'Darurat', 'targetAmount': 100000},
        now: DateTime(2026, 12, 26),
      );
      h.container.read(queueRevisionProvider.notifier).bump();

      await goOnline();
      expect(h.api.calls, contains('POST /savings/targets'));
      expect(h.api.calls, contains('POST /savings/targets/target-1/entries'));
      expect(h.api.savedAmountOf(uidA, 'target-1'), 10000);
      expect(await h.store.readSavingsQueue(uidA), isEmpty);
    });

    test('409 INSUFFICIENT_SAVINGS / ID_CONFLICT → Gagal, tidak menahan '
        'antrean lain; buang lalu catat ulang dengan UUID baru', () async {
      await signIn();
      goOffline();
      await h.flush();

      final target = await h.api.createTarget(
        name: 'Darurat',
        targetAmount: 100000,
      );
      h.api.seedEntry(
        uidA,
        SavingsEntry(
          id: 'server-entry-1',
          targetId: target.id,
          type: SavingsEntryType.deposit,
          amount: 20000,
          note: '',
          date: '2026-12-26',
          createdAt: DateTime(2026, 12, 26),
        ),
      );
      await h.store.enqueueSavings(
        uid: uidA,
        id: 'bad-withdraw',
        operation: SavingsOperation.createEntry,
        targetId: target.id,
        payload: <String, dynamic>{
          'type': 'withdraw',
          'amount': 99999,
          'note': '',
          'date': '2026-12-26',
        },
        now: DateTime(2026, 12, 26),
      );
      await h.store.enqueueSavings(
        uid: uidA,
        id: 'good-deposit',
        operation: SavingsOperation.createEntry,
        targetId: target.id,
        payload: <String, dynamic>{
          'type': 'deposit',
          'amount': 5000,
          'note': '',
          'date': '2026-12-26',
        },
        now: DateTime(2026, 12, 26),
      );
      h.container.read(queueRevisionProvider.notifier).bump();

      await goOnline();
      final failed = await h.store.getQueuedSavings(uidA, 'bad-withdraw');
      expect(failed!.status, QueueStatus.failed);
      expect(failed.failureCode, SavingsFailureCode.insufficientSavings);
      expect(await h.store.getQueuedSavings(uidA, 'good-deposit'), isNull);
      expect(h.api.savedAmountOf(uidA, target.id), 25000);

      await h.container
          .read(savingsQueueControllerProvider.notifier)
          .discardFailed('bad-withdraw');
      expect(await h.store.readSavingsQueue(uidA), isEmpty);

      // ID_CONFLICT juga ditandai Gagal, bisa dibuang & dicatat ulang.
      h.api.failureFor = (call, id) => call == 'POST /savings/targets'
          ? const BackendFailure(409, 'ID_CONFLICT', 'Conflict')
          : null;
      goOffline();
      await h.flush();
      final newTargetId = await h.container
          .read(savingsQueueControllerProvider.notifier)
          .createTarget(name: 'Konflik', targetAmount: 10000);
      await goOnline();
      final conflicted = await h.store.getQueuedSavings(uidA, newTargetId);
      expect(conflicted!.status, QueueStatus.failed);
      expect(conflicted.failureCode, SavingsFailureCode.idConflict);
    });

    test('DELETE tertunda tabungan dikirim SEBELUM POST tabungan; '
        'antrean transaksi kosong tetap tersinkron; 409 DELETE buang antrean '
        '+ muat ulang + pesan', () async {
      await signIn();
      final target = await h.api.createTarget(
        name: 'Awal',
        targetAmount: 100000,
      );
      final entry = await h.api.createEntry(
        target.id,
        type: SavingsEntryType.deposit,
        amount: 10000,
        note: '',
        date: '2026-12-26',
      );

      goOffline();
      await h.flush();
      // Entri server dihapus offline: sudah attempted → pending_delete.
      h.store.seedSavings(queuedSavings(
        entry.id,
        operation: SavingsOperation.createEntry,
        targetId: target.id,
        payload: <String, dynamic>{
          'type': 'deposit',
          'amount': 10000,
          'note': '',
          'date': '2026-12-26',
        },
        attempted: true,
        status: QueueStatus.pendingDelete,
        seq: 1,
      ));
      // Target baru dibuat offline dan setor di antrean.
      final newTargetId = 'target-baru';
      h.store.seedSavings(queuedSavings(
        newTargetId,
        operation: SavingsOperation.createTarget,
        targetId: newTargetId,
        payload: <String, dynamic>{'name': 'Baru', 'targetAmount': 50000},
        seq: 2,
      ));
      h.store.seedSavings(queuedSavings(
        'entry-baru',
        operation: SavingsOperation.createEntry,
        targetId: newTargetId,
        payload: <String, dynamic>{
          'type': 'deposit',
          'amount': 7000,
          'note': '',
          'date': '2026-12-26',
        },
        seq: 3,
      ));

      // DELETE entry kena 409 INSUFFICIENT_SAVINGS → keluarkan dari antrean,
      // muat ulang data server, jangan tahan POST target & entry baru.
      h.api.failureFor = (call, id) =>
          call == 'DELETE /savings/entries' && id == entry.id
              ? const BackendFailure(
                  409,
                  'INSUFFICIENT_SAVINGS',
                  'Insufficient savings balance',
                )
              : null;

      h.api.calls.clear();
      await goOnline();
      final deleteIndex = h.api.calls.indexOf('DELETE /savings/entries/${entry.id}');
      final postTargetIndex =
          h.api.calls.indexOf('POST /savings/targets');
      expect(deleteIndex, greaterThanOrEqualTo(0));
      expect(postTargetIndex, greaterThanOrEqualTo(0));
      expect(deleteIndex, lessThan(postTargetIndex));
      expect(h.api.calls, contains('GET /savings/targets'));
      expect(await h.store.readSavingsQueue(uidA), isEmpty);
      expect(await h.store.readSavingsPendingDelete(uidA), isEmpty);
      expect(
        h.container.read(savingsSyncNoticeProvider),
        contains('tidak cukup'),
      );
    });

    test('network / 401 / 5xx → pending + break, attempted tetap true',
        () async {
      await signIn();
      goOffline();
      await h.flush();

      final target = await h.api.createTarget(
        name: 'Awal',
        targetAmount: 100000,
      );
      h.store.seedSavings(queuedSavings(
        'entry-1',
        operation: SavingsOperation.createEntry,
        targetId: target.id,
        payload: <String, dynamic>{
          'type': 'deposit',
          'amount': 10000,
          'note': '',
          'date': '2026-12-26',
        },
        seq: 1,
      ));
      h.store.seedSavings(queuedSavings(
        'entry-2',
        operation: SavingsOperation.createEntry,
        targetId: target.id,
        payload: <String, dynamic>{
          'type': 'deposit',
          'amount': 20000,
          'note': '',
          'date': '2026-12-26',
        },
        seq: 2,
      ));
      h.api.failureFor = (call, id) =>
          call == 'POST /savings/targets/:id/entries' && id == 'entry-1'
              ? const BackendFailure(503)
              : null;

      await goOnline();
      final first = await h.store.getQueuedSavings(uidA, 'entry-1');
      final second = await h.store.getQueuedSavings(uidA, 'entry-2');
      expect(first!.status, QueueStatus.pending);
      expect(first.attempted, isTrue);
      expect(second!.attempted, isFalse);
      expect(
        h.api.calls
            .where((c) => c == 'POST /savings/targets/${target.id}/entries'),
        hasLength(1),
      );
    });

    test('Snapshot gagal setelah POST sukses → serverConfirmed, '
        'tidak dihitung dua kali', () async {
      await signIn();
      goOffline();
      await h.flush();

      await h.container.read(savingsQueueControllerProvider.notifier).createTarget(
            name: 'Tersimpan',
            targetAmount: 100000,
          );
      h.txApi.getSummaryErrorCode = 'network';
      h.txApi.listErrorCode = 'network';

      await goOnline();
      final queue = await h.store.readSavingsQueue(uidA);
      expect(queue, hasLength(1));
      expect(queue.single.status, QueueStatus.pending);
      expect(queue.single.attempted, isTrue);
      expect(queue.single.serverConfirmed, isTrue);
      expect(h.api.targetsOf(uidA), hasLength(1));
    });

    test('Ubah target & hapus target/entry server langsung ke API '
        '(tidak diantrekan); 409 dilempar', () async {
      await signIn();
      goOffline();
      await h.flush();

      final target = await h.api.createTarget(
        name: 'Server',
        targetAmount: 100000,
      );
      final entry = await h.api.createEntry(
        target.id,
        type: SavingsEntryType.deposit,
        amount: 5000,
        note: '',
        date: '2026-12-26',
      );

      // Mutasi data server langsung API & tidak pernah masuk antrean;
      // 409 dari server dilempar ke UI (wajib online).
      await goOnline();
      h.api.failureFor = (call, id) => call == 'DELETE /savings/entries'
          ? const BackendFailure(
              409,
              'INSUFFICIENT_SAVINGS',
              'Insufficient savings balance',
            )
          : null;
      await expectLater(
        () => h.container
            .read(savingsQueueControllerProvider.notifier)
            .deleteEntry(entry.id),
        throwsA(isA<BackendFailure>().having((e) => e.statusCode, 'status', 409)),
      );
      expect(await h.store.readSavingsQueue(uidA), isEmpty);
      h.api.failureFor = null;

      await goOnline();
      await h.container
          .read(savingsQueueControllerProvider.notifier)
          .deleteEntry(entry.id);
      expect(h.api.calls, contains('DELETE /savings/entries/${entry.id}'));
      expect(await h.store.readSavingsQueue(uidA), isEmpty);

      await h.container
          .read(savingsQueueControllerProvider.notifier)
          .deleteTarget(target.id);
      expect(h.api.calls, contains('DELETE /savings/targets/${target.id}'));
      expect(h.api.targetsOf(uidA), isEmpty);
      expect(await h.store.readSavingsQueue(uidA), isEmpty);
    });

    test('Hapus target di antrean: belum attempted buang lokal beserta '
        'entry-nya; sudah attempted → DELETE saat online', () async {
      await signIn();
      goOffline();
      await h.flush();

      final controller = h.container.read(savingsQueueControllerProvider.notifier);
      final targetId = await controller.createTarget(
        name: 'Batal',
        targetAmount: 50000,
      );
      await controller.createEntry(
        targetId: targetId,
        type: SavingsEntryType.deposit,
        amount: 10000,
        note: '',
        date: '2026-12-26',
      );
      await controller.deleteTarget(targetId);
      expect(await h.store.readSavingsQueue(uidA), isEmpty);
      expect(h.api.calls, isEmpty);

      // Target sudah attempted (terkirim di server), dihapus saat offline.
      final sentTarget = await h.api.createTarget(
        name: 'Terkirim',
        targetAmount: 50000,
      );
      h.store.seedSavings(queuedSavings(
        sentTarget.id,
        operation: SavingsOperation.createTarget,
        targetId: sentTarget.id,
        payload: <String, dynamic>{
          'name': 'Terkirim',
          'targetAmount': 50000,
        },
        attempted: true,
        seq: 5,
      ));
      await controller.deleteTarget(sentTarget.id);
      expect(await h.store.readSavingsQueue(uidA), isEmpty);
      expect(await h.store.readSavingsPendingDelete(uidA), hasLength(1));

      await goOnline();
      expect(
        h.api.calls,
        contains('DELETE /savings/targets/${sentTarget.id}'),
      );
      expect(h.api.targetsOf(uidA), isEmpty);
      expect(await h.store.readSavingsPendingDelete(uidA), isEmpty);
    });

    test('Replay createTarget dengan nama/nominal berbeda → PATCH dengan isi '
        'lokal sebelum dikonfirmasi', () async {
      await signIn();
      goOffline();
      await h.flush();

      // Server sudah punya target dengan UUID yang sama (POST replay) tetapi
      // nama/nominal lama.
      const id = 'target-replay';
      h.api.seedTarget(
        uidA,
        SavingsTarget(
          id: id,
          name: 'Lama',
          targetAmount: 50000,
          savedAmount: 0,
          createdAt: DateTime(2026, 12, 26),
        ),
      );
      h.store.seedSavings(queuedSavings(
        id,
        operation: SavingsOperation.createTarget,
        targetId: id,
        payload: <String, dynamic>{'name': 'Baru', 'targetAmount': 90000},
      ));
      h.container.read(queueRevisionProvider.notifier).bump();

      h.api.calls.clear();
      await goOnline();
      expect(h.api.calls, contains('POST /savings/targets'));
      expect(h.api.calls, contains('PATCH /savings/targets/$id'));
      expect(h.api.targetsOf(uidA).single.name, 'Baru');
      expect(h.api.targetsOf(uidA).single.targetAmount, 90000);
      expect(await h.store.readSavingsQueue(uidA), isEmpty);
    });

    test('Kegagalan PATCH setelah replay createTarget mengikuti kontrak antrean',
        () async {
      await signIn();
      goOffline();
      await h.flush();

      const id = 'target-patch-gagal';
      h.api.seedTarget(
        uidA,
        SavingsTarget(
          id: id,
          name: 'Lama',
          targetAmount: 50000,
          savedAmount: 0,
          createdAt: DateTime(2026, 12, 26),
        ),
      );
      h.store.seedSavings(queuedSavings(
        id,
        operation: SavingsOperation.createTarget,
        targetId: id,
        payload: <String, dynamic>{'name': 'Baru', 'targetAmount': 90000},
      ));
      h.container.read(queueRevisionProvider.notifier).bump();
      h.api.failureFor = (call, _) => call == 'PATCH /savings/targets'
          ? const BackendFailure(409, 'ID_CONFLICT', 'Conflict')
          : null;

      await goOnline();
      final failed = await h.store.getQueuedSavings(uidA, id);
      expect(failed!.status, QueueStatus.failed);
      expect(failed.failureCode, SavingsFailureCode.idConflict);
      expect(failed.attempted, isTrue);
      expect(h.api.targetsOf(uidA).single.name, 'Lama');

      // Retryable (503) → kembali pending dengan attempted=true, PATCH diulang.
      h.api.failureFor = (call, _) => call == 'PATCH /savings/targets'
          ? const BackendFailure(503)
          : null;
      await h.container.read(savingsQueueControllerProvider.notifier)
          .updateQueuedTarget(id, name: 'Baru', targetAmount: 90000);
      await h.flush();
      final pending = await h.store.getQueuedSavings(uidA, id);
      expect(pending!.status, QueueStatus.pending);
      expect(pending.attempted, isTrue);

      h.api.failureFor = null;
      goOffline();
      await h.flush();
      await goOnline();
      expect(await h.store.readSavingsQueue(uidA), isEmpty);
      expect(h.api.targetsOf(uidA).single.name, 'Baru');
      expect(h.api.targetsOf(uidA).single.targetAmount, 90000);
    });

    test('Hapus target server & discardFailed target membuang entry antrean '
        'yatim', () async {
      await signIn();
      final serverTarget = await h.api.createTarget(
        name: 'Server',
        targetAmount: 100000,
      );
      goOffline();
      await h.flush();

      final controller = h.container.read(savingsQueueControllerProvider.notifier);
      await controller.createEntry(
        targetId: serverTarget.id,
        type: SavingsEntryType.deposit,
        amount: 10000,
        note: '',
        date: '2026-12-26',
      );
      await controller.createEntry(
        targetId: serverTarget.id,
        type: SavingsEntryType.deposit,
        amount: 20000,
        note: '',
        date: '2026-12-26',
      );

      // Target Gagal di antrean ikut dibuang beserta entry-nya.
      h.store.seedSavings(queuedSavings(
        'failed-target',
        operation: SavingsOperation.createTarget,
        targetId: 'failed-target',
        payload: <String, dynamic>{'name': 'Gagal', 'targetAmount': 70000},
        status: QueueStatus.failed,
        attempted: true,
      ));
      await controller.createEntry(
        targetId: 'failed-target',
        type: SavingsEntryType.deposit,
        amount: 5000,
        note: '',
        date: '2026-12-26',
      );
      await controller.discardFailed('failed-target');
      final afterDiscard = await h.store.readSavingsQueue(uidA);
      expect(afterDiscard.where((e) => e.targetId == 'failed-target'), isEmpty);
      expect(afterDiscard, hasLength(2));

      // Target server dihapus online → seluruh entry antrean miliknya ikut
      // dibuang, tidak ada POST entry yatim saat sinkronisasi berikutnya.
      await goOnline();
      h.api.calls.clear();
      await controller.deleteTarget(serverTarget.id);
      await h.flush();
      expect(
        h.api.calls,
        contains('DELETE /savings/targets/${serverTarget.id}'),
      );
      expect(
        h.api.calls.where((c) => c.startsWith('POST /savings/targets/')
            && c.endsWith('/entries')),
        isEmpty,
      );
      expect(await h.store.readSavingsQueue(uidA), isEmpty);
      expect(h.api.targetsOf(uidA), isEmpty);
    });

    test('POST entry 404 tanpa target di antrean → dibuang dari antrean '
        '(bukan Gagal) + notice, antrean lain tetap jalan', () async {
      await signIn();
      goOffline();
      await h.flush();

      await h.store.enqueueSavings(
        uid: uidA,
        id: 'orphan-entry',
        operation: SavingsOperation.createEntry,
        targetId: 'target-hilang',
        entryId: 'orphan-entry',
        payload: <String, dynamic>{
          'type': 'deposit',
          'amount': 10000,
          'note': '',
          'date': '2026-12-26',
        },
        now: DateTime(2026, 12, 26),
      );
      final controller = h.container.read(savingsQueueControllerProvider.notifier);
      final newTargetId = await controller.createTarget(
        name: 'Baru',
        targetAmount: 100000,
      );
      await controller.createEntry(
        targetId: newTargetId,
        type: SavingsEntryType.deposit,
        amount: 15000,
        note: '',
        date: '2026-12-26',
      );
      h.container.read(savingsSyncNoticeProvider.notifier).clear();

      await goOnline();
      expect(await h.store.getQueuedSavings(uidA, 'orphan-entry'), isNull);
      expect(h.container.read(savingsSyncNoticeProvider),
          contains('Target sudah dihapus'));
      expect(await h.store.readSavingsQueue(uidA), isEmpty);
      expect(h.api.targetsOf(uidA), hasLength(1));
      expect(h.api.savedAmountOf(uidA, newTargetId), 15000);
    });

    test('Halaman riwayat tambahan dibersihkan saat hapus entri dan nextCursor '
        'konsisten setelah recompute', () async {
      await signIn();
      const targetId = 't-page';
      h.api.seedTarget(
        uidA,
        SavingsTarget(
          id: targetId,
          name: 'Banyak',
          targetAmount: 1000000,
          savedAmount: 0,
          createdAt: DateTime(2026, 12, 26),
        ),
      );
      for (var i = 0; i < 25; i++) {
        h.api.seedEntry(
          uidA,
          SavingsEntry(
            id: 'e-${i.toString().padLeft(2, '0')}',
            targetId: targetId,
            type: SavingsEntryType.deposit,
            amount: 1000,
            note: 'Entri $i',
            date: '2026-12-26',
            createdAt: DateTime(2026, 12, 26, 10, i),
          ),
        );
      }

      final view = h.container.read(savingsViewControllerProvider.notifier);
      await view.load(force: true);
      await h.flush();
      expect(
        h.container.read(savingsViewControllerProvider)
            .entriesByTarget[targetId]!.items,
        hasLength(20),
      );
      expect(
        h.container.read(savingsViewControllerProvider)
            .entriesByTarget[targetId]!.hasMore,
        isTrue,
      );

      await view.loadMoreEntries(targetId);
      await h.flush();
      expect(
        h.container.read(savingsViewControllerProvider)
            .entriesByTarget[targetId]!.items,
        hasLength(25),
      );
      expect(
        h.container.read(savingsViewControllerProvider)
            .entriesByTarget[targetId]!.hasMore,
        isFalse,
      );

      // Recompute (mis. akibat perubahan antrean) tidak boleh mengembalikan
      // nextCursor ke halaman pertama.
      h.container.read(queueRevisionProvider.notifier).bump();
      await h.flush();
      expect(
        h.container.read(savingsViewControllerProvider)
            .entriesByTarget[targetId]!.hasMore,
        isFalse,
      );

      final callsBeforeDelete = h.api.calls.length;
      await h.container
          .read(savingsQueueControllerProvider.notifier)
          .deleteEntry('e-24');
      await h.flush();
      final afterDelete = h.container
          .read(savingsViewControllerProvider)
          .entriesByTarget[targetId]!;
      expect(afterDelete.items, hasLength(24));
      expect(afterDelete.items.any((e) => e.id == 'e-24'), isFalse);
      expect(afterDelete.hasMore, isFalse);
      expect(
        h.api.calls.skip(callsBeforeDelete).where(
              (c) => c.contains('&cursor='),
            ),
        isEmpty,
      );
    });

    test('Ubah target server online → PATCH langsung & refresh cache, '
        'tidak diantrekan; error dilempar', () async {
      await signIn();
      final serverTarget = await h.api.createTarget(
        name: 'Lama',
        targetAmount: 100000,
      );
      final view = h.container.read(savingsViewControllerProvider.notifier);
      await view.load(force: true);
      await h.flush();
      expect(
        h.container.read(savingsViewControllerProvider).targets.single.name,
        'Lama',
      );

      h.api.calls.clear();
      await h.container
          .read(savingsQueueControllerProvider.notifier)
          .updateTarget(serverTarget.id, name: 'Baru', targetAmount: 250000);
      await h.flush();
      expect(h.api.calls, contains('PATCH /savings/targets/${serverTarget.id}'));
      expect(h.api.targetsOf(uidA).single.name, 'Baru');
      expect(h.api.targetsOf(uidA).single.targetAmount, 250000);
      expect(await h.store.readSavingsQueue(uidA), isEmpty);
      final cached = h.container
          .read(savingsViewControllerProvider)
          .targets
          .single;
      expect(cached.name, 'Baru');
      expect(cached.targetAmount, 250000);
      expect((await h.store.readSnapshot(uidA))!.savingsTargets!.single.name,
          'Baru');

      h.api.failureFor = (call, _) => call == 'PATCH /savings/targets'
          ? const BackendFailure(404)
          : null;
      await expectLater(
        () => h.container
            .read(savingsQueueControllerProvider.notifier)
            .updateTarget(serverTarget.id, name: 'Gagal', targetAmount: 1),
        throwsA(isA<BackendFailure>().having((e) => e.statusCode, 'status', 404)),
      );
      expect(await h.store.readSavingsQueue(uidA), isEmpty);
      expect(h.api.targetsOf(uidA).single.name, 'Baru');
    });
  });

  group('Snapshot tabungan per target', () {
    test('saveSnapshotPart merge first-page per target, tidak menimpa target lain', () async {
      await signIn();
      final now = DateTime(2026, 12, 26, 10);
      final t1 = SavingsTarget(id: 't1', name: 'Target 1', targetAmount: 100000, savedAmount: 10000, createdAt: now);
      final t2 = SavingsTarget(id: 't2', name: 'Target 2', targetAmount: 200000, savedAmount: 20000, createdAt: now);
      final page1 = SavingsEntryPage(
        items: [SavingsEntry(id: 'e1', targetId: 't1', type: SavingsEntryType.deposit, amount: 10000, note: 'awal', date: '2026-12-26', createdAt: now)],
        nextCursor: null,
      );
      final page2 = SavingsEntryPage(
        items: [SavingsEntry(id: 'e2', targetId: 't2', type: SavingsEntryType.deposit, amount: 20000, note: 'awal', date: '2026-12-26', createdAt: now)],
        nextCursor: null,
      );

      await h.store.saveSnapshot(
        uidA,
        OfflineSnapshot(
          savingsTargets: [t1, t2],
          savingsEntryFirstPages: {'t1': page1, 't2': page2},
          cachedAt: now,
        ),
      );

      final page2Updated = SavingsEntryPage(
        items: [SavingsEntry(id: 'e2b', targetId: 't2', type: SavingsEntryType.deposit, amount: 30000, note: 'update', date: '2026-12-27', createdAt: now)],
        nextCursor: 'next',
      );

      await saveSnapshotPart(
        h.container.read(_refProvider),
        uidA,
        savingsEntryFirstPages: {'t2': page2Updated},
      );

      final snapshot = await h.store.readSnapshot(uidA);
      expect(snapshot, isNotNull);
      expect(snapshot!.savingsEntryFirstPages!.keys.toSet(), {'t1', 't2'});
      expect(snapshot.savingsEntryFirstPages!['t1']!.items.single.id, 'e1');
      expect(snapshot.savingsEntryFirstPages!['t2']!.items.single.id, 'e2b');
      expect(snapshot.savingsTargets, hasLength(2));
    });
  });
}
