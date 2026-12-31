import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/features/auth/data/auth_gateway.dart';
import 'package:sukutumbuh_mobile/features/auth/data/auth_repository.dart';
import 'package:sukutumbuh_mobile/features/savings/models/queued_savings.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';

import 'fakes.dart';

Future<void> seedLocalData(FakeOfflineStore store) async {
  for (final uid in ['uid-1', 'uid-2']) {
    await store.saveCache(uid, 'snapshot', 'data-$uid');
    await store.enqueue(
      uid: uid,
      id: 'tx-$uid',
      type: TransactionType.expense,
      amount: 1000,
      description: 'Catatan $uid',
      date: '2026-12-31',
      now: DateTime(2026, 12, 31),
    );
    await store.enqueueSavings(
      uid: uid,
      id: 'sav-$uid',
      operation: SavingsOperation.createTarget,
      targetId: 'target-$uid',
      payload: const <String, dynamic>{},
      now: DateTime(2026, 12, 31),
    );
  }
}

void main() {
  late FakeAuthGateway auth;
  late FakeProfileApi api;
  late FakeOfflineStore store;
  late AuthRepository repo;

  setUp(() async {
    auth = FakeAuthGateway();
    api = FakeProfileApi(auth);
    store = FakeOfflineStore();
    repo = AuthRepository(auth, api, store);
    await auth.signInAs('uid-1', email: 'andi@example.com');
    await seedLocalData(store);
  });

  tearDown(() => auth.dispose());

  test('hapus akun Firebase gagal: cache & antrean tetap dibersihkan setelah DELETE /me sukses',
      () async {
    final user = auth.currentFakeUser!
      ..deleteShouldFail = true
      ..deleteFailureCode = 'requires-recent-login';

    await expectLater(
      repo.deleteAccount(email: 'andi@example.com', password: 'rahasia123'),
      throwsA(isA<AccountDeleteFailure>()),
    );

    expect(api.calls, ['DELETE /me']);
    expect(user.calls, contains('delete'));
    expect(await store.readCache('uid-1', 'snapshot'), isNull);
    expect(await store.readQueue('uid-1'), isEmpty);
    expect(await store.readSavingsQueue('uid-1'), isEmpty);
    // Data akun lain tidak ikut terhapus.
    expect(await store.readCache('uid-2', 'snapshot'), 'data-uid-2');
    expect(await store.readQueue('uid-2'), hasLength(1));
    expect(await store.readSavingsQueue('uid-2'), hasLength(1));
  });

  test('hapus akun berhasil: cache & antrean dibersihkan setelah DELETE /me sukses',
      () async {
    final user = auth.currentFakeUser!;

    await repo.deleteAccount(email: 'andi@example.com', password: 'rahasia123');

    expect(api.calls, ['DELETE /me']);
    expect(user.calls, contains('delete'));
    expect(await store.readCache('uid-1', 'snapshot'), isNull);
    expect(await store.readQueue('uid-1'), isEmpty);
    expect(await store.readSavingsQueue('uid-1'), isEmpty);
    expect(await store.readCache('uid-2', 'snapshot'), 'data-uid-2');
  });

  test('DELETE /me gagal: cache lokal tidak dibersihkan dan Firebase tidak dihapus',
      () async {
    api.deleteMeErrorCode = '500';
    final user = auth.currentFakeUser!;

    await expectLater(
      repo.deleteAccount(email: 'andi@example.com', password: 'rahasia123'),
      throwsA(isA<BackendFailure>()),
    );

    expect(api.calls, ['DELETE /me']);
    expect(user.calls, isNot(contains('delete')));
    expect(await store.readCache('uid-1', 'snapshot'), 'data-uid-1');
    expect(await store.readQueue('uid-1'), hasLength(1));
    expect(await store.readSavingsQueue('uid-1'), hasLength(1));
  });
}
