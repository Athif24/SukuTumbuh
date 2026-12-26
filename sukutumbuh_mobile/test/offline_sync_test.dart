import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/core/offline/offline_providers.dart';
import 'package:sukutumbuh_mobile/features/auth/providers/auth_providers.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/offline_snapshot.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/queued_transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction_summary.dart';
import 'package:sukutumbuh_mobile/features/transactions/providers/offline_sync_controller.dart';
import 'package:sukutumbuh_mobile/features/transactions/providers/transactions_providers.dart';

import 'fakes.dart';

const String uidA = 'uid-A';
const String uidB = 'uid-B';

final RegExp uuidV4 = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  caseSensitive: false,
);

QueuedTransaction queuedItem(
  String id, {
  String uid = uidA,
  int amount = 10000,
  String description = 'Kopi',
  QueueStatus status = QueueStatus.pending,
  bool attempted = false,
  int revision = 1,
  QueueFailureKind? failureKind,
}) {
  final now = DateTime(2026, 12, 26, 10);
  return QueuedTransaction(
    id: id,
    accountUid: uid,
    type: TransactionType.expense,
    amount: amount,
    description: description,
    date: '2026-12-26',
    status: status,
    attempted: attempted,
    revision: revision,
    failureKind: failureKind,
    createdAt: now,
    updatedAt: now,
  );
}

class _Harness {
  _Harness({bool connected = true}) {
    auth = FakeAuthGateway();
    api = FakeTransactionsApi(auth);
    store = FakeOfflineStore();
    connectivity = FakeConnectivityGateway(connected: connected);
    container = ProviderContainer(
      overrides: [
        authGatewayProvider.overrideWithValue(auth),
        transactionsApiProvider.overrideWithValue(api),
        offlineStoreProvider.overrideWithValue(store),
        connectivityGatewayProvider.overrideWithValue(connectivity),
      ],
    );
    // Aktifkan listener koneksi & status offline.
    container.read(offlineSyncControllerProvider);
    container.read(offlineSyncControllerProvider.notifier);
  }

  late final FakeAuthGateway auth;
  late final FakeTransactionsApi api;
  late final FakeOfflineStore store;
  late final FakeConnectivityGateway connectivity;
  late final ProviderContainer container;

  Future<void> flush() async {
    for (var i = 0; i < 6; i++) {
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

void main() {
  late _Harness h;

  setUp(() => h = _Harness());

  tearDown(() => h.dispose());

  Future<void> signIn([String uid = uidA]) async {
    await h.auth.signInAs(uid);
    await h.flush();
  }

  Future<void> createViaQueue({
    int amount = 10000,
    String description = 'Kopi',
  }) =>
      h.container.read(offlineQueueControllerProvider.notifier).create(
            type: TransactionType.expense,
            amount: amount,
            description: description,
            date: '2026-12-26',
          );

  group('Antrean offline & idempotensi', () {
    test('Catatan baru selalu ber-UUID client dan masuk antrean saat offline',
        () async {
      await signIn();
      h.connectivity.setConnected(false);
      await h.flush();

      await createViaQueue(amount: 15000, description: 'Makan siang');

      final queue = await h.store.readQueue(uidA);
      expect(queue, hasLength(1));
      expect(queue.single.status, QueueStatus.pending);
      expect(queue.single.attempted, isFalse);
      expect(queue.single.description, 'Makan siang');
      expect(uuidV4.hasMatch(queue.single.id), isTrue);
      expect(h.api.calls, isNot(contains('POST /transactions')));
      expect(
        effectiveSummary(
          TransactionSummary(totalIncome: 0, totalExpense: 0, balance: 0),
          queue,
        ).balance,
        -15000,
      );
    });

    test('Antrean tahan saat aplikasi ditutup lalu dibuka ulang', () async {
      await signIn();
      h.connectivity.setConnected(false);
      await h.flush();
      await createViaQueue(description: 'Teh');
      final queuedId = (await h.store.readQueue(uidA)).single.id;

      // Simulasi aplikasi dimatikan: container lama dibuang, store dipakai ulang.
      final savedStore = h.store;
      final savedApi = h.api;
      h.connectivity.dispose();
      h.container.dispose();

      final reopened = ProviderContainer(
        overrides: [
          authGatewayProvider.overrideWithValue(h.auth),
          transactionsApiProvider.overrideWithValue(savedApi),
          offlineStoreProvider.overrideWithValue(savedStore),
          connectivityGatewayProvider.overrideWithValue(
            FakeConnectivityGateway(connected: false),
          ),
        ],
      );
      addTearDown(reopened.dispose);
      reopened.read(offlineSyncControllerProvider.notifier);
      final queue = await savedStore.readQueue(uidA);
      expect(queue, hasLength(1));
      expect(queue.single.id, queuedId);
      expect(queue.single.status, QueueStatus.pending);
    });

    test('Koneksi pulih mengirim satu kali dengan UUID yang sama, tanpa saldo dobel',
        () async {
      await signIn();
      h.connectivity.setConnected(false);
      await h.flush();
      await createViaQueue(amount: 7000, description: 'Roti');
      final queuedId = (await h.store.readQueue(uidA)).single.id;

      h.connectivity.setConnected(true);
      await h.flush();
      expect(
        h.api.calls.where((c) => c == 'POST /transactions'),
        hasLength(1),
      );
      final items = (await h.api.listTransactions()).items;
      expect(items, hasLength(1));
      expect(items.single.id, queuedId);
      expect(items.single.description, 'Roti');
      expect(await h.store.readQueue(uidA), isEmpty);
      expect((await h.store.readSnapshot(uidA))!.summary!.balance, -7000);
      expect(
        h.container.read(transactionSummaryControllerProvider).value!.balance,
        -7000,
      );
    });

    test('Sinkronisasi bersamaan (single-flight) tidak mengirim duplikat',
        () async {
      await signIn();
      h.connectivity.setConnected(false);
      await h.flush();
      await createViaQueue(description: 'Coba ganda');
      final queuedId = (await h.store.readQueue(uidA)).single.id;
      final gate = Completer<void>();
      h.api.createGate = gate;
      h.connectivity.setConnected(true);

      final first = h.container.read(offlineSyncControllerProvider.notifier).sync();
      final second = h.container.read(offlineSyncControllerProvider.notifier).sync();
      await Future<void>.delayed(Duration.zero);
      gate.complete();
      await Future.wait([first, second]);
      await h.flush();

      expect(
        h.api.calls.where((c) => c == 'POST /transactions'),
        hasLength(1),
      );
      expect((await h.api.listTransactions()).items.single.id, queuedId);
    });

    test('Sinkronisasi ulang berulang tidak menduplikasi catatan', () async {
      await signIn();
      h.connectivity.setConnected(false);
      await h.flush();
      await createViaQueue(description: 'Idempoten');
      final queuedId = (await h.store.readQueue(uidA)).single.id;

      h.connectivity.setConnected(true);
      await h.flush();
      await h.container.read(offlineSyncControllerProvider.notifier).sync();
      await h.flush();

      expect(
        h.api.calls.where((c) => c == 'POST /transactions'),
        hasLength(1),
      );
      expect((await h.api.listTransactions()).items, hasLength(1));
      expect((await h.api.listTransactions()).items.single.id, queuedId);
    });

    test('200 dengan isi berbeda mengirim PATCH agar perubahan lokal tidak hilang',
        () async {
      await signIn(uidB);
      h.connectivity.setConnected(true);

      // Server sudah menyimpan id ini dari percobaan pertama, dengan isi lama.
      h.api.seedWithId(
        uidB,
        TransactionItem(
          id: 'fixed-id',
          type: TransactionType.expense,
          amount: 10000,
          description: 'Isi lama',
          date: '2026-12-26',
          createdAt: DateTime(2026, 12, 26),
        ),
      );
      h.store.seedQueued(
        queuedItem(
          'fixed-id',
          uid: uidB,
          amount: 12000,
          description: 'Isi baru pengguna',
          attempted: true,
          status: QueueStatus.pending,
        ),
      );

      await h.container.read(offlineSyncControllerProvider.notifier).sync();

      expect(h.api.calls, contains('PATCH /transactions/fixed-id'));
      final saved = (await h.api.listTransactions()).items.single;
      expect(saved.description, 'Isi baru pengguna');
      expect(saved.amount, 12000);
      expect(await h.store.readQueue(uidB), isEmpty);
    });
  });

  group('Klasifikasi error', () {
    for (final entry in {'network': 'jaringan', '401': '401', '500': '500'}.entries) {
      test('Error ${entry.value} → pending (coba lagi), bukan Gagal', () async {
        await signIn();
        h.connectivity.setConnected(false);
        await h.flush();
        await createViaQueue(description: 'Coba lagi');
        final id = (await h.store.readQueue(uidA)).single.id;

        h.api.createErrorCode = entry.key == 'network' ? 'network' : entry.key;
        h.connectivity.setConnected(true);
        await h.flush();

        final item = (await h.store.readQueue(uidA)).single;
        expect(item.id, id);
        expect(item.status, QueueStatus.pending);
        expect(item.failureKind, isNull);
        expect(item.attempted, isTrue);
      });
    }

    for (final entry in {'400': QueueFailureKind.badRequest, '409': QueueFailureKind.conflict}.entries) {
      test('Error ${entry.key} → Gagal (${entry.value.name})', () async {
        await signIn();
        h.connectivity.setConnected(false);
        await h.flush();
        await createViaQueue(description: 'Salah');
        final id = (await h.store.readQueue(uidA)).single.id;

        h.api.createErrorCode = entry.key;
        h.connectivity.setConnected(true);
        await h.flush();

        final item = (await h.store.readQueue(uidA)).single;
        expect(item.id, id);
        expect(item.status, QueueStatus.failed);
        expect(item.failureKind, entry.value);
      });
    }

    test('Item gagal 400/409 tidak menghalangi antrean lain', () async {
      await signIn();
      h.store.seedQueued(queuedItem('conflict-id', description: 'Bentrok'));
      h.store.seedQueued(queuedItem('good-id', description: 'Aman'));
      h.store.seedQueued(queuedItem('bad-id', description: '400'));
      // ID milik akun lain → backend mengembalikan 409.
      h.api.seedWithId(
        uidB,
        TransactionItem(
          id: 'conflict-id',
          type: TransactionType.expense,
          amount: 1000,
          description: 'Milik akun lain',
          date: '2026-12-26',
          createdAt: DateTime(2026, 12, 26),
        ),
      );
      h.api.createErrorCodeFor = (id) => id == 'bad-id' ? '400' : null;

      await h.container.read(offlineSyncControllerProvider.notifier).sync();

      expect(h.api.calls.where((c) => c == 'POST /transactions'), hasLength(3));
      final queue = await h.store.readQueue(uidA);
      expect(queue.map((e) => e.id), {'bad-id', 'conflict-id'});
      expect(
        queue.firstWhere((e) => e.id == 'bad-id').failureKind,
        QueueFailureKind.badRequest,
      );
      expect(
        queue.firstWhere((e) => e.id == 'conflict-id').failureKind,
        QueueFailureKind.conflict,
      );
      expect((await h.api.listTransactions()).items.single.id, 'good-id');
      expect((await h.store.readSnapshot(uidA))!.summary!.balance, -10000);
    });
  });

  group('Ubah, hapus, dan perbaiki item antrean', () {
    test('Ubah & hapus sebelum terkirim tidak menyentuh server', () async {
      await signIn();
      h.connectivity.setConnected(false);
      await h.flush();
      await createViaQueue(amount: 5000, description: 'Awal');
      final id = (await h.store.readQueue(uidA)).single.id;

      final handled = await h.container
          .read(offlineQueueControllerProvider.notifier)
          .update(
            id: id,
            type: TransactionType.expense,
            amount: 8000,
            description: 'Diubah',
            date: '2026-12-26',
          );
      expect(handled, isTrue);
      expect((await h.store.readQueue(uidA)).single.description, 'Diubah');
      expect((await h.store.readQueue(uidA)).single.amount, 8000);

      final deleted = await h.container
          .read(offlineQueueControllerProvider.notifier)
          .delete(id);
      expect(deleted, isTrue);
      expect(await h.store.readQueue(uidA), isEmpty);
      expect(await h.store.readPendingDelete(uidA), isEmpty);
      expect(h.api.calls, isNot(contains('POST /transactions')));
      expect(h.api.calls, isNot(contains('DELETE /transactions/$id')));
    });

    test('Hapus item yang sudah pernah dicoba kirim → DELETE tertunda, 404 dianggap sukses',
        () async {
      await signIn();
      h.connectivity.setConnected(false);
      await h.flush();
      h.store.seedQueued(
        queuedItem(
          'attempted-id',
          description: 'Pernah dicoba',
          attempted: true,
          status: QueueStatus.pending,
        ),
      );

      final handled = await h.container
          .read(offlineQueueControllerProvider.notifier)
          .delete('attempted-id');
      expect(handled, isTrue);
      expect(await h.store.readQueue(uidA), isEmpty);
      expect(await h.store.readPendingDelete(uidA), hasLength(1));

      // 404: catatan memang belum ada di server → tetap dianggap sukses.
      h.connectivity.setConnected(true);
      await h.container.read(offlineSyncControllerProvider.notifier).sync();
      expect(h.api.calls, contains('DELETE /transactions/attempted-id'));
      expect(await h.store.readPendingDelete(uidA), isEmpty);
    });

    test('Hapus item attempted yang sudah tersimpan di server ikut menghapus server',
        () async {
      await signIn();
      h.connectivity.setConnected(false);
      await h.flush();
      // POST sebelumnya berhasil di server tetapi responsnya hilang; saat app
      // dibuka ulang resetStaleSending mengembalikan status ke pending.
      h.api.seedWithId(
        uidA,
        TransactionItem(
          id: 'saved-id',
          type: TransactionType.expense,
          amount: 10000,
          description: 'Sudah di server',
          date: '2026-12-26',
          createdAt: DateTime(2026, 12, 26),
        ),
      );
      h.store.seedQueued(
        queuedItem(
          'saved-id',
          attempted: true,
          status: QueueStatus.pending,
          revision: 2,
        ),
      );

      final handled = await h.container
          .read(offlineQueueControllerProvider.notifier)
          .delete('saved-id');
      expect(handled, isTrue);
      expect(await h.store.readPendingDelete(uidA), hasLength(1));

      h.connectivity.setConnected(true);
      await h.flush();
      expect(h.api.calls, contains('DELETE /transactions/saved-id'));
      expect((await h.api.listTransactions()).items, isEmpty);
      expect(await h.store.readPendingDelete(uidA), isEmpty);
    });

    test('Memperbaiki item gagal 409 memakai UUID baru', () async {
      await signIn();
      h.api.seedWithId(
        uidB,
        TransactionItem(
          id: 'old-conflict',
          type: TransactionType.expense,
          amount: 10000,
          description: 'Milik akun lain',
          date: '2026-12-26',
          createdAt: DateTime(2026, 12, 26),
        ),
      );
      h.store.seedQueued(
        queuedItem(
          'old-conflict',
          status: QueueStatus.failed,
          attempted: true,
          revision: 2,
          failureKind: QueueFailureKind.conflict,
        ),
      );
      h.api.createErrorCode = '409';
      await h.container.read(offlineSyncControllerProvider.notifier).sync();
      expect((await h.store.readQueue(uidA)).single.status, QueueStatus.failed);

      h.api.createErrorCode = null;
      final handled = await h.container
          .read(offlineQueueControllerProvider.notifier)
          .update(
            id: 'old-conflict',
            type: TransactionType.expense,
            amount: 11000,
            description: 'Diperbaiki',
            date: '2026-12-26',
          );
      expect(handled, isTrue);
      await h.flush();
      expect(await h.store.readQueue(uidA), isEmpty);
      expect(await h.store.getQueued(uidA, 'old-conflict'), isNull);
      final saved = (await h.api.listTransactions()).items.single;
      expect(saved.id, isNot('old-conflict'));
      expect(uuidV4.hasMatch(saved.id), isTrue);
      expect(saved.description, 'Diperbaiki');
      expect(saved.amount, 11000);
    });
  });

  group('Isolasi akun', () {
    test('Antrean & cache terisolasi per akun dan tidak ikut tersinkron', () async {
      await signIn(uidA);
      h.connectivity.setConnected(false);
      await h.flush();
      await createViaQueue(description: 'Milik A');
      await h.store.saveSnapshot(
        uidA,
        OfflineSnapshot(
          summary: const TransactionSummary(totalIncome: 0, totalExpense: 9000, balance: -9000),
          cachedAt: DateTime(2026, 12, 26),
        ),
      );

      await h.auth.signInAs(uidB);
      await h.flush();
      expect(await h.store.readQueue(uidB), isEmpty);
      expect(await h.store.readSnapshot(uidB), isNull);

      await createViaQueue(description: 'Milik B');
      expect(await h.store.readQueue(uidB), hasLength(1));
      expect((await h.store.readQueue(uidA)).single.description, 'Milik A');

      h.connectivity.setConnected(true);
      await h.flush();

      final itemsA = (await h.api.listTransactions()).items;
      expect(itemsA.map((e) => e.description), contains('Milik B'));
      expect(itemsA.map((e) => e.description), isNot(contains('Milik A')));
      expect(await h.store.readQueue(uidA), hasLength(1));

      await h.auth.signInAs(uidA);
      await h.flush();
      expect(await h.store.readQueue(uidA), hasLength(1));
      expect((await h.store.readQueue(uidA)).single.description, 'Milik A');
    });
  });

  group('Status offline & cache', () {
    test('Error jaringan pada request menandai status offline walau koneksi dilaporkan aktif',
        () async {
      await signIn();
      h.store.seedQueued(
        queuedItem('net-1', attempted: true),
      );
      h.api.createErrorCode = 'network'; // statusCode == null → error jaringan

      await h.container.read(offlineSyncControllerProvider.notifier).sync();

      expect(h.container.read(offlineStatusProvider).isOffline, isTrue);
      final item = (await h.store.readQueue(uidA)).single;
      expect(item.status, QueueStatus.pending);
      expect(item.attempted, isTrue);
    });

    test('clearAccount menghapus cache dan antrean akun saja', () async {
      await signIn(uidA);
      h.store.seedQueued(queuedItem('a-1', uid: uidA));
      await h.store.saveSnapshot(
        uidA,
        OfflineSnapshot(
          summary: const TransactionSummary(totalIncome: 0, totalExpense: 0, balance: 0),
          cachedAt: DateTime(2026, 12, 26),
        ),
      );
      h.store.seedQueued(queuedItem('b-1', uid: uidB));

      await h.store.clearAccount(uidA);

      expect(await h.store.readQueue(uidA), isEmpty);
      expect(await h.store.readSnapshot(uidA), isNull);
      expect(await h.store.readQueue(uidB), hasLength(1));
    });
  });
}
