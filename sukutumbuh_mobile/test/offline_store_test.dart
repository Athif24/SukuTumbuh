import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sukutumbuh_mobile/core/offline/offline_database.dart';
import 'package:sukutumbuh_mobile/core/offline/sqflite_offline_store.dart';
import 'package:sukutumbuh_mobile/features/savings/models/queued_savings.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/offline_snapshot.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/queued_transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction_page.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction_summary.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Directory tempDir;
  late Database db;
  late SqfliteOfflineStore store;

  const uidA = 'user-a';
  const uidB = 'user-b';
  final now = DateTime(2026, 12, 26, 10);

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('sukutumbuh_offline_test_');
    db = await OfflineDatabase.open(
      path: '${tempDir.path}/${OfflineDatabase.fileName}',
    );
    store = SqfliteOfflineStore(db);
  });

  tearDown(() async {
    await db.close();
    await tempDir.delete(recursive: true);
  });

  Future<void> seed({
    String uid = uidA,
    String id = 'id-1',
    QueueStatus status = QueueStatus.pending,
    bool attempted = false,
    QueueFailureKind? failureKind,
    int revision = 1,
    int amount = 10000,
  }) async {
    await store.enqueue(
      uid: uid,
      id: id,
      type: TransactionType.expense,
      amount: amount,
      description: 'Kopi',
      date: '2026-12-26',
      now: now,
    );
    if (attempted || status != QueueStatus.pending || failureKind != null) {
      await db.update(
        OfflineDatabase.tableOutbox,
        <String, Object?>{
          'status': status.dbValue,
          'attempted': attempted ? 1 : 0,
          'failure_kind': failureKind?.dbValue,
          'revision': revision,
        },
        where: 'account_uid = ? AND id = ?',
        whereArgs: [uid, id],
      );
    }
  }

  group('migrasi skema awal', () {
    test('membuat tabel, kolom, indeks, dan versi 1', () async {
      final versionRows = await db.rawQuery('PRAGMA user_version');
      expect((versionRows.first['user_version'] as int?),
          OfflineDatabase.version);

      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name",
      );
      final names = tables.map((r) => r['name']).toList();
      expect(names, contains(OfflineDatabase.tableCache));
      expect(names, contains(OfflineDatabase.tableOutbox));

      final columns = await db.rawQuery(
        'PRAGMA table_info(outbox)',
      );
      final columnNames = columns.map((r) => r['name']).toList();
      for (final expected in [
        'id',
        'account_uid',
        'type',
        'amount',
        'description',
        'date',
        'status',
        'attempted',
        'failure_kind',
        'failure_reason',
        'revision',
        'created_at_ms',
        'updated_at_ms',
      ]) {
        expect(columnNames, contains(expected), reason: 'kolom $expected');
      }

      final indexes = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index'",
      );
      expect(
        indexes.map((r) => r['name']),
        contains('idx_outbox_uid_status_created'),
      );
    });

    test('open ulang file yang sudah ada tidak kehilangan data', () async {
      await store.saveCache(uidA, 'snapshot', '{"cached":true}');
      await db.close();
      db = await OfflineDatabase.open(
        path: '${tempDir.path}/${OfflineDatabase.fileName}',
      );
      store = SqfliteOfflineStore(db);
      expect(await store.readCache(uidA, 'snapshot'), '{"cached":true}');
    });
  });

  group('filter account_uid', () {
    test('cache dan snapshot terisolasi per akun', () async {
      final snapshot = OfflineSnapshot(
        summary: const TransactionSummary(
          totalIncome: 5000,
          totalExpense: 2000,
          balance: 3000,
        ),
        recent: [
          TransactionItem(
            id: 'srv-1',
            type: TransactionType.income,
            amount: 5000,
            description: 'Gaji',
            date: '2026-12-25',
            createdAt: DateTime(2026, 12, 25),
          ),
        ],
        historyFirstPage: const TransactionPage(
          items: [],
          nextCursor: 'cursor-1',
        ),
        cachedAt: now,
      );

      await store.saveSnapshot(uidA, snapshot);
      expect(await store.readSnapshot(uidA), isNotNull);
      expect((await store.readSnapshot(uidA))!.summary!.balance, 3000);
      expect(await store.readSnapshot(uidB), isNull);

      await store.saveCache(uidB, 'meta', 'b');
      expect(await store.readCache(uidA, 'meta'), isNull);
      expect(await store.readCache(uidB, 'meta'), 'b');

      await store.deleteCache(uidB, 'meta');
      expect(await store.readSnapshot(uidA), isNotNull);
    });

    test('antrean, pendingCount, resetStaleSending, dan clearAccount di-scope uid',
        () async {
      await seed(uid: uidA, id: 'a-1');
      await seed(
        uid: uidA,
        id: 'a-2',
        status: QueueStatus.sending,
        attempted: true,
        revision: 2,
      );
      await seed(uid: uidB, id: 'b-1', amount: 25000);

      expect((await store.readQueue(uidA)).map((e) => e.id).toList(), ['a-1', 'a-2']);
      expect((await store.readQueue(uidB)).map((e) => e.id).toList(), ['b-1']);
      expect(await store.pendingCount(uidA), 2);
      expect(await store.pendingCount(uidB), 1);
      expect(await store.getQueued(uidB, 'a-1'), isNull);

      await store.resetStaleSending(uidA);
      final stale = await store.getQueued(uidA, 'a-2');
      expect(stale!.status, QueueStatus.pending);
      expect(stale.revision, 3);
      expect(stale.attempted, isTrue);
      expect((await store.getQueued(uidB, 'b-1'))!.revision, 1);

      await store.saveSnapshot(uidA, OfflineSnapshot.empty);
      await store.clearAccount(uidA);
      expect(await store.readQueue(uidA), isEmpty);
      expect(await store.readSnapshot(uidA), isNull);
      expect((await store.readQueue(uidB)).map((e) => e.id).toList(), ['b-1']);
    });
  });

  group('syarat revision dan status', () {
    test('markSending CAS hanya berhasil sekali per revisi', () async {
      await seed();
      expect(await store.markSending(uidA, 'id-1', expectedRevision: 1), 2);
      expect(await store.markSending(uidA, 'id-1', expectedRevision: 1), isNull);
      expect(await store.markSending(uidA, 'id-1', expectedRevision: 2), isNull);
      expect(await store.markSending(uidB, 'id-1', expectedRevision: 1), isNull);

      final row = await store.getQueued(uidA, 'id-1');
      expect(row!.status, QueueStatus.sending);
      expect(row.attempted, isTrue);
      expect(row.revision, 2);
    });

    test('markPending dan markFailed menolak revisi/status yang tidak cocok',
        () async {
      await seed();
      expect(
        await store.markFailed(
          uidA,
          'id-1',
          expectedRevision: 1,
          kind: QueueFailureKind.badRequest,
        ),
        isFalse,
      );
      expect(await store.markSending(uidA, 'id-1', expectedRevision: 1), 2);
      expect(await store.markPending(uidA, 'id-1', expectedRevision: 1), isFalse);
      expect(
        await store.markFailed(
          uidB,
          'id-1',
          expectedRevision: 2,
          kind: QueueFailureKind.badRequest,
        ),
        isFalse,
      );
      // Error jaringan/401/5xx: kembali ke pending, bukan gagal permanen.
      expect(await store.markPending(uidA, 'id-1', expectedRevision: 2), isTrue);
      expect((await store.getQueued(uidA, 'id-1'))!.status, QueueStatus.pending);

      expect(await store.markSending(uidA, 'id-1', expectedRevision: 2), 3);
      expect(
        await store.markFailed(
          uidA,
          'id-1',
          expectedRevision: 3,
          kind: QueueFailureKind.conflict,
          reason: 'Conflict',
        ),
        isTrue,
      );
      expect((await store.getQueued(uidA, 'id-1'))!.status, QueueStatus.failed);
      // Item gagal hanya bisa diperbaiki lewat updateQueued(resetToPending: true).
      expect(
        await store.markPending(uidA, 'id-1', expectedRevision: 3),
        isFalse,
      );
    });

    test('updateQueued menolak sending, revisi salah, dan newId non-409',
        () async {
      await seed(attempted: true, revision: 2);
      expect(
        await store.updateQueued(uidA, 'id-1',
            expectedRevision: 1, amount: 20000),
        isFalse,
      );
      expect(
        await store.updateQueued(uidB, 'id-1',
            expectedRevision: 2, amount: 20000),
        isFalse,
      );
      expect(
        await store.updateQueued(uidA, 'id-1',
            expectedRevision: 2, amount: 20000, newId: 'new-uuid'),
        isFalse,
      );
      expect(
        await store.updateQueued(uidA, 'id-1',
            expectedRevision: 2, amount: 20000),
        isTrue,
      );
      expect((await store.getQueued(uidA, 'id-1'))!.amount, 20000);
      expect((await store.getQueued(uidA, 'id-1'))!.revision, 3);

      expect(await store.markSending(uidA, 'id-1', expectedRevision: 3), 4);
      expect(
        await store.updateQueued(uidA, 'id-1',
            expectedRevision: 4, amount: 30000),
        isFalse,
      );
    });

    test('perbaikan 409 wajib UUID baru dan reset ke pending', () async {
      await seed(
        status: QueueStatus.failed,
        attempted: true,
        failureKind: QueueFailureKind.conflict,
        revision: 2,
      );
      expect(
        await store.updateQueued(uidA, 'id-1',
            expectedRevision: 2, description: 'Kopi susu'),
        isFalse,
      );
      expect(
        await store.updateQueued(
          uidA,
          'id-1',
          expectedRevision: 2,
          description: 'Kopi susu',
          newId: 'new-uuid',
          resetToPending: true,
          clearAttempted: true,
        ),
        isTrue,
      );
      expect(await store.getQueued(uidA, 'id-1'), isNull);
      final fixed = await store.getQueued(uidA, 'new-uuid');
      expect(fixed!.status, QueueStatus.pending);
      expect(fixed.attempted, isFalse);
      expect(fixed.failureKind, isNull);
      expect(fixed.description, 'Kopi susu');
      expect(fixed.revision, 3);
    });

    test('removeQueued memeriksa expectedRevision dan account_uid', () async {
      await seed();
      expect(
        await store.removeQueued(uidB, 'id-1', expectedRevision: 1),
        isFalse,
      );
      expect(
        await store.removeQueued(uidA, 'id-1', expectedRevision: 99),
        isFalse,
      );
      expect(
        await store.removeQueued(uidA, 'id-1', expectedRevision: 1),
        isTrue,
      );
      expect(await store.getQueued(uidA, 'id-1'), isNull);
    });
  });

  group('penanda pernah dicoba kirim & penghapusan tertunda', () {
    test('belum pernah dicoba kirim → hapus langsung membuang baris', () async {
      await seed();
      expect(await store.requestDelete(uidA, 'id-1'), isTrue);
      expect(await store.getQueued(uidA, 'id-1'), isNull);
      expect(await store.readPendingDelete(uidA), isEmpty);
    });

    test('pernah dicoba kirim → pending_delete, tidak tampil & tidak dihitung',
        () async {
      await seed(attempted: true, revision: 2);
      expect(await store.requestDelete(uidA, 'id-1'), isFalse);
      expect(await store.readQueue(uidA), isEmpty);
      expect(await store.pendingCount(uidA), 0);
      expect((await store.getQueued(uidA, 'id-1'))!.isPendingDelete, isTrue);
      final pending = await store.readPendingDelete(uidA);
      expect(pending.map((e) => e.id), ['id-1']);
      expect(pending.single.status, QueueStatus.pendingDelete);
      expect(pending.single.attempted, isTrue);
      expect(await store.requestDelete(uidA, 'id-1'), isFalse);
      expect(await store.removeQueued(uidA, 'id-1', expectedRevision: 3),
          isTrue);
      expect(await store.readPendingDelete(uidA), isEmpty);
    });

    test('status sending tidak boleh dihapus', () async {
      await seed(
        status: QueueStatus.sending,
        attempted: true,
        revision: 2,
      );
      expect(await store.requestDelete(uidA, 'id-1'), isNull);
      expect((await store.getQueued(uidA, 'id-1'))!.status,
          QueueStatus.sending);
    });
  });

  test('transaction menjalankan beberapa operasi secara atomik', () async {
    await seed();
    await store.transaction((txn) async {
      await txn.removeQueued(uidA, 'id-1', expectedRevision: 1);
      await txn.saveSnapshot(uidA, OfflineSnapshot.empty);
    });
    expect(await store.readQueue(uidA), isEmpty);
    expect(await store.readSnapshot(uidA), isNotNull);
  });

  test('markServerConfirmed kembali ke pending tanpa mengubah attempted',
      () async {
    await seed(status: QueueStatus.sending, attempted: true, revision: 2);
    expect(
      await store.markServerConfirmed(uidA, 'id-1', expectedRevision: 1),
      isFalse,
    );
    expect(
      await store.markServerConfirmed(uidB, 'id-1', expectedRevision: 2),
      isFalse,
    );
    expect(
      await store.markServerConfirmed(uidA, 'id-1', expectedRevision: 2),
      isTrue,
    );
    final confirmed = await store.getQueued(uidA, 'id-1');
    expect(confirmed!.status, QueueStatus.pending);
    expect(confirmed.attempted, isTrue);
    expect(confirmed.serverConfirmed, isTrue);
    expect(confirmed.revision, 2);
    expect(
      await store.markServerConfirmed(uidA, 'id-1', expectedRevision: 2),
      isFalse,
    );
  });

  test('migrasi v1 → v2 menambah server_confirmed tanpa kehilangan baris',
      () async {
    final path = '${tempDir.path}/migration.db';
    await db.close();
    final v1 = await openDatabase(
      path,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE outbox (
            id             TEXT PRIMARY KEY,
            account_uid    TEXT NOT NULL,
            type           TEXT NOT NULL,
            amount         INTEGER NOT NULL,
            description    TEXT NOT NULL,
            date           TEXT NOT NULL,
            status         TEXT NOT NULL,
            attempted      INTEGER NOT NULL DEFAULT 0,
            failure_kind   TEXT,
            failure_reason TEXT,
            revision       INTEGER NOT NULL DEFAULT 1,
            created_at_ms  INTEGER NOT NULL,
            updated_at_ms  INTEGER NOT NULL
          )
        ''');
      },
    );
    await v1.insert('outbox', {
      'id': 'warisan',
      'account_uid': uidA,
      'type': 'expense',
      'amount': 10000,
      'description': 'Kopi lama',
      'date': '2026-12-26',
      'status': 'pending',
      'attempted': 0,
      'revision': 1,
      'created_at_ms': now.millisecondsSinceEpoch,
      'updated_at_ms': now.millisecondsSinceEpoch,
    });
    await v1.close();

    final upgraded = await OfflineDatabase.open(path: path);
    addTearDown(upgraded.close);
    final columns = await upgraded.rawQuery('PRAGMA table_info(outbox)');
    expect(columns.map((c) => c['name']), contains('server_confirmed'));
    final migrated = await SqfliteOfflineStore(upgraded).getQueued(uidA, 'warisan');
    expect(migrated!.description, 'Kopi lama');
    expect(migrated.serverConfirmed, isFalse);
  });

  group('antrean tabungan (v3 additive)', () {
    Future<SavingsQueueItem> seedSavings({
      String uid = uidA,
      String id = 'sav-1',
      SavingsOperation operation = SavingsOperation.createEntry,
      String targetId = 'target-1',
      String? entryId,
      Map<String, dynamic>? payload,
      QueueStatus status = QueueStatus.pending,
      bool attempted = false,
      bool serverConfirmed = false,
      SavingsFailureCode? failureCode,
      int revision = 1,
      int? seq,
    }) async {
      await store.enqueueSavings(
        uid: uid,
        id: id,
        operation: operation,
        targetId: targetId,
        entryId: entryId,
        payload: payload ??
            <String, dynamic>{
              'type': 'deposit',
              'amount': 25000,
              'note': '',
              'date': '2026-12-26',
            },
        now: now,
      );
      if (status != QueueStatus.pending ||
          attempted ||
          serverConfirmed ||
          failureCode != null ||
          revision != 1 ||
          seq != null) {
        await db.update(
          OfflineDatabase.tableSavingsOutbox,
          <String, Object?>{
            'status': status.dbValue,
            'attempted': attempted ? 1 : 0,
            'server_confirmed': serverConfirmed ? 1 : 0,
            'failure_code': failureCode?.dbValue,
            'revision': revision,
            'seq': ?seq,
          },
          where: 'account_uid = ? AND id = ?',
          whereArgs: [uid, id],
        );
      }
      return (await store.getQueuedSavings(uid, id))!;
    }

    test('skema v3 membuat savings_outbox dengan kolom dan indeks', () async {
      final versionRows = await db.rawQuery('PRAGMA user_version');
      expect(versionRows.first['user_version'], 3);

      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name",
      );
      expect(
        tables.map((r) => r['name']),
        contains(OfflineDatabase.tableSavingsOutbox),
      );

      final columns = await db.rawQuery(
        'PRAGMA table_info(savings_outbox)',
      );
      final columnNames = columns.map((r) => r['name']).toList();
      for (final expected in [
        'id',
        'account_uid',
        'operation',
        'target_id',
        'entry_id',
        'payload',
        'status',
        'attempted',
        'server_confirmed',
        'failure_code',
        'failure_reason',
        'revision',
        'seq',
        'created_at_ms',
        'updated_at_ms',
      ]) {
        expect(columnNames, contains(expected), reason: 'kolom $expected');
      }

      final indexes = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index'",
      );
      expect(
        indexes.map((r) => r['name']),
        contains('idx_savings_outbox_uid_status_seq'),
      );
    });

    test('seq monotonik, filter uid, pendingCount dan clearAccount', () async {
      await seed();
      final first = await seedSavings(id: 's-1');
      final second = await seedSavings(id: 's-2');
      expect(first.seq, 1);
      expect(second.seq, 2);
      await seedSavings(uid: uidB, id: 'b-s-1');

      expect((await store.readSavingsQueue(uidA)).map((e) => e.id).toList(),
          ['s-1', 's-2']);
      expect((await store.readSavingsQueue(uidB)).map((e) => e.id).toList(),
          ['b-s-1']);
      expect(await store.pendingCount(uidA), 3); // 1 transaksi + 2 tabungan
      expect(await store.pendingCount(uidB), 1);
      expect(await store.getQueuedSavings(uidB, 's-1'), isNull);

      await store.resetStaleSavingsSending(uidA);
      await store.clearAccount(uidA);
      expect(await store.readSavingsQueue(uidA), isEmpty);
      expect(await store.readQueue(uidA), isEmpty);
      expect((await store.readSavingsQueue(uidB)).map((e) => e.id).toList(),
          ['b-s-1']);
    });

    test('CAS markSavingsSending/Failed/ServerConfirmed dan updateQueuedSavings',
        () async {
      await seedSavings();
      expect(
        await store.markSavingsSending(uidA, 'sav-1', expectedRevision: 1),
        2,
      );
      expect(
        await store.markSavingsSending(uidA, 'sav-1', expectedRevision: 1),
        isNull,
      );
      expect(
        await store.markSavingsFailed(
          uidB,
          'sav-1',
          expectedRevision: 2,
          kind: SavingsFailureCode.insufficientSavings,
        ),
        isFalse,
      );
      expect(
        await store.markSavingsFailed(
          uidA,
          'sav-1',
          expectedRevision: 2,
          kind: SavingsFailureCode.insufficientSavings,
          reason: 'Saldo tidak cukup',
        ),
        isTrue,
      );
      final failed = (await store.getQueuedSavings(uidA, 'sav-1'))!;
      expect(failed.status, QueueStatus.failed);
      expect(failed.failureCode, SavingsFailureCode.insufficientSavings);
      expect(failed.failureReason, 'Saldo tidak cukup');
      expect(
        await store.updateQueuedSavings(
          uidA,
          'sav-1',
          expectedRevision: 2,
          payload: {'amount': 10000},
        ),
        isFalse,
      );
      expect(
        await store.updateQueuedSavings(
          uidA,
          'sav-1',
          expectedRevision: 2,
          payload: {'amount': 10000},
          resetToPending: true,
        ),
        isTrue,
      );
      expect((await store.getQueuedSavings(uidA, 'sav-1'))!.amount, 10000);
      expect(
        await store.markSavingsSending(uidA, 'sav-1', expectedRevision: 3),
        4,
      );
      expect(
        await store.markSavingsServerConfirmed(
          uidA,
          'sav-1',
          expectedRevision: 4,
        ),
        isTrue,
      );
      final confirmed = (await store.getQueuedSavings(uidA, 'sav-1'))!;
      expect(confirmed.status, QueueStatus.pending);
      expect(confirmed.attempted, isTrue);
      expect(confirmed.serverConfirmed, isTrue);
      expect(confirmed.revision, 4);
    });

    test('requestDeleteSavings: belum attempted buang lokal, attempted tertunda',
        () async {
      await seedSavings(id: 'local', attempted: false);
      expect(await store.requestDeleteSavings(uidA, 'local'), isTrue);
      expect(await store.getQueuedSavings(uidA, 'local'), isNull);

      await seedSavings(
        id: 'sent',
        operation: SavingsOperation.deleteEntry,
        targetId: 't-1',
        entryId: 'srv-e-1',
        attempted: true,
        revision: 2,
      );
      expect(await store.requestDeleteSavings(uidA, 'sent'), isFalse);
      expect(await store.readSavingsQueue(uidA), isEmpty);
      expect(await store.pendingCount(uidA), 0);
      final pending = await store.readSavingsPendingDelete(uidA);
      expect(pending.map((e) => e.id), ['sent']);
      expect(pending.single.status, QueueStatus.pendingDelete);
      expect(await store.removeQueuedSavings(uidA, 'sent', expectedRevision: 3),
          isTrue);
      expect(await store.readSavingsPendingDelete(uidA), isEmpty);
    });

    test('resetStaleSavingsSending mengembalikan sending ke pending', () async {
      await seedSavings(
        status: QueueStatus.sending,
        attempted: true,
        revision: 2,
      );
      expect((await store.getQueuedSavings(uidA, 'sav-1'))!.status,
          QueueStatus.sending);
      await store.resetStaleSavingsSending(uidA);
      final reset = (await store.getQueuedSavings(uidA, 'sav-1'))!;
      expect(reset.status, QueueStatus.pending);
      expect(reset.revision, 3);
      expect(reset.attempted, isTrue);
    });

    test('migrasi v2 → v3 menambah savings_outbox tanpa hilang data lama',
        () async {
      final path = '${tempDir.path}/migration-v3.db';
      await db.close();
      final v2 = await openDatabase(
        path,
        version: 2,
        onCreate: (db, version) async {
          await OfflineDatabase.onCreate(db, 2);
        },
      );
      await v2.insert('cache', {
        'account_uid': uidA,
        'key': 'snapshot',
        'payload': '{"warisan":true}',
        'updated_at_ms': now.millisecondsSinceEpoch,
      });
      await v2.insert('outbox', {
        'id': 'tx-warisan',
        'account_uid': uidA,
        'type': 'expense',
        'amount': 10000,
        'description': 'Kopi lama',
        'date': '2026-12-26',
        'status': 'pending',
        'attempted': 0,
        'server_confirmed': 0,
        'revision': 1,
        'created_at_ms': now.millisecondsSinceEpoch,
        'updated_at_ms': now.millisecondsSinceEpoch,
      });
      await v2.close();

      final upgraded = await OfflineDatabase.open(path: path);
      addTearDown(upgraded.close);
      final migratedStore = SqfliteOfflineStore(upgraded);
      expect(await migratedStore.readCache(uidA, 'snapshot'), '{"warisan":true}');
      expect((await migratedStore.getQueued(uidA, 'tx-warisan'))!.description,
          'Kopi lama');
      final tables = await upgraded.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      );
      expect(tables.map((r) => r['name']),
          contains(OfflineDatabase.tableSavingsOutbox));
      await migratedStore.enqueueSavings(
        uid: uidA,
        id: 'sav-baru',
        operation: SavingsOperation.createTarget,
        targetId: 'sav-baru',
        payload: {'name': 'Liburan', 'targetAmount': 500000},
        now: now,
      );
      expect((await migratedStore.getQueuedSavings(uidA, 'sav-baru'))!.seq, 1);
      expect(await migratedStore.pendingCount(uidA), 2);
    });
  });
}
