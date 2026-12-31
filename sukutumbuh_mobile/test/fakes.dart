import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:sukutumbuh_mobile/core/offline/connectivity_gateway.dart';
import 'package:sukutumbuh_mobile/features/reminders/data/reminder_notification_gateway.dart';
import 'package:sukutumbuh_mobile/core/offline/offline_store.dart';
import 'package:sukutumbuh_mobile/features/auth/data/auth_gateway.dart';
import 'package:sukutumbuh_mobile/features/auth/data/password_reset_api.dart';
import 'package:sukutumbuh_mobile/features/home/data/profile_api.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/offline_snapshot.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/queued_transaction.dart';
import 'package:sukutumbuh_mobile/features/home/models/profile.dart';
import 'package:sukutumbuh_mobile/features/savings/data/savings_api.dart';
import 'package:sukutumbuh_mobile/features/savings/models/queued_savings.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_entry.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_entry_page.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_target.dart';
import 'package:sukutumbuh_mobile/features/statistics/models/transaction_statistics.dart';
import 'package:sukutumbuh_mobile/features/statistics/utils/statistics_calculator.dart';
import 'package:sukutumbuh_mobile/features/transactions/data/transactions_api.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction_page.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction_summary.dart';
import 'package:sukutumbuh_mobile/features/update/data/app_version_info.dart';
import 'package:sukutumbuh_mobile/features/update/data/github_release_api.dart';
import 'package:sukutumbuh_mobile/features/update/data/update_installer.dart';

class FakeAuthUser implements AppAuthUser {
  FakeAuthUser(this.uid, {this.email, this.displayName});

  @override
  final String uid;

  @override
  String? email;

  @override
  String? displayName;

  FakeAuthGateway? gateway;
  final List<String> calls = [];

  bool deleteShouldFail = false;
  String? deleteFailureCode;
  String? updatePasswordErrorCode;
  String? getIdTokenErrorCode;
  bool passwordUpdated = false;

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async {
    calls.add(forceRefresh ? 'getIdToken(force)' : 'getIdToken');
    if (getIdTokenErrorCode != null) {
      throw AuthFailure(getIdTokenErrorCode!);
    }
    return 'fake-token-$uid';
  }

  @override
  Future<void> updateDisplayName(String? name) async {
    calls.add('updateDisplayName:$name');
    displayName = name;
  }

  @override
  Future<void> updatePassword(String newPassword) async {
    calls.add('updatePassword');
    if (updatePasswordErrorCode != null) {
      throw AuthFailure(updatePasswordErrorCode!);
    }
    passwordUpdated = true;
  }

  @override
  Future<void> delete() async {
    calls.add('delete');
    if (deleteShouldFail) {
      throw AuthFailure(deleteFailureCode ?? 'network-request-failed');
    }
    gateway?.removeUser(this);
  }
}

class FakeAuthGateway implements AuthGateway {
  FakeAuthGateway() : _controller = StreamController<AppAuthUser?>.broadcast();

  final StreamController<AppAuthUser?> _controller;
  FakeAuthUser? _current;
  final List<String> calls = [];

  String? signInErrorCode;
  String? registerErrorCode;
  String? reauthenticateErrorCode;
  Completer<void>? reauthenticateGate;

  @override
  AppAuthUser? get currentUser => _current;

  FakeAuthUser? get currentFakeUser => _current;

  @override
  Stream<AppAuthUser?> authStateChanges() async* {
    yield _current;
    yield* _controller.stream;
  }

  Future<FakeAuthUser> signInAs(
    String uid, {
    String? name,
    String? email,
  }) async {
    final user = FakeAuthUser(
      uid,
      email: email ?? '$uid@example.com',
      displayName: name,
    )..gateway = this;
    _current = user;
    _controller.add(user);
    return user;
  }

  void removeUser(FakeAuthUser user) {
    if (_current?.uid == user.uid) {
      _current = null;
      _controller.add(null);
    }
  }

  @override
  Future<AppAuthUser> signIn({
    required String email,
    required String password,
  }) async {
    calls.add('signIn');
    if (signInErrorCode != null) throw AuthFailure(signInErrorCode!);
    return signInAs('uid-1', name: 'Andi', email: email);
  }

  @override
  Future<AppAuthUser> register({
    required String email,
    required String password,
  }) async {
    calls.add('register');
    if (registerErrorCode != null) throw AuthFailure(registerErrorCode!);
    return signInAs('uid-1', name: null, email: email);
  }

  @override
  Future<void> reauthenticate({
    required String email,
    required String password,
  }) async {
    calls.add('reauthenticate');
    if (reauthenticateGate != null) await reauthenticateGate!.future;
    if (reauthenticateErrorCode != null) {
      throw AuthFailure(reauthenticateErrorCode!);
    }
  }

  @override
  Future<void> signOut() async {
    calls.add('signOut');
    removeUser(_current!);
  }

  void dispose() => _controller.close();
}

class FakePasswordResetApi implements PasswordResetApi {
  final List<String> calls = [];

  BackendFailure? failure;

  @override
  Future<void> sendPasswordResetEmail(String email) async {
    calls.add('POST /api/auth/forgot-password:$email');
    if (failure != null) throw failure!;
  }
}

class FakeProfileApi implements ProfileApi {
  FakeProfileApi(this._auth);

  final FakeAuthGateway _auth;
  final List<String> calls = [];
  final Map<String, Profile> profiles = {};

  String? getMeErrorCode;
  String? patchNameErrorCode;
  String? deleteMeErrorCode;
  Completer<void>? getMeGate;
  Completer<void>? patchNameGate;

  Profile _profileFor(FakeAuthUser user) =>
      profiles[user.uid] ??
      Profile(
        firebaseUid: user.uid,
        email: user.email,
        name: user.displayName,
        createdAt: DateTime(2026),
      );

  @override
  Future<Profile> getMe() async {
    calls.add('GET /me');
    if (getMeGate != null) await getMeGate!.future;
    if (getMeErrorCode != null) {
      throw BackendFailure(int.tryParse(getMeErrorCode!));
    }
    final user = _auth.currentFakeUser;
    if (user == null) throw const BackendFailure(401);
    return _profileFor(user);
  }

  @override
  Future<Profile> patchName(String name) async {
    calls.add('PATCH /me:$name');
    if (patchNameGate != null) await patchNameGate!.future;
    if (patchNameErrorCode != null) {
      throw BackendFailure(int.tryParse(patchNameErrorCode!));
    }
    final user = _auth.currentFakeUser;
    if (user == null) throw const BackendFailure(401);
    final profile = Profile(
      firebaseUid: user.uid,
      email: user.email,
      name: name,
      createdAt: DateTime(2026),
    );
    profiles[user.uid] = profile;
    return profile;
  }

  @override
  Future<void> deleteMe() async {
    calls.add('DELETE /me');
    if (deleteMeErrorCode != null) {
      throw BackendFailure(int.tryParse(deleteMeErrorCode!));
    }
    final user = _auth.currentFakeUser;
    if (user != null) profiles.remove(user.uid);
  }
}

class FakeConnectivityGateway implements ConnectivityGateway {
  FakeConnectivityGateway({bool connected = true})
      : _connected = connected,
        _controller = StreamController<bool>.broadcast();

  bool _connected;
  final StreamController<bool> _controller;

  @override
  Future<bool> isConnected() async => _connected;

  @override
  Stream<bool> get onConnectedChanged => _controller.stream;

  void setConnected(bool value) {
    if (_connected == value) return;
    _connected = value;
    _controller.add(value);
  }

  void dispose() => _controller.close();
}

/// In-memory [OfflineStore] yang mengikuti aturan revision/status yang sama
/// dengan `SqfliteOfflineStore`; bisa dipakai ulang antar `pumpWidget` untuk
/// simulasi aplikasi dimatikan lalu dibuka lagi.
class FakeOfflineStore implements OfflineStore {
  final Map<String, String> _cache = {};
  final Map<String, QueuedTransaction> _outbox = {};
  final Map<String, SavingsQueueItem> _savingsOutbox = {};
  int _savingsSeq = 0;
  Completer<void>? _txnTail;
  bool pendingCountShouldFail = false;
  Completer<void>? pendingCountGate;

  String _cacheKey(String uid, String key) => '$uid|$key';

  @override
  Future<T> transaction<T>(Future<T> Function(OfflineStore store) action) async {
    // Serialkan seperti Database.transaction di SqfliteOfflineStore agar
    // read-modify-write snapshot tidak saling menimpa saat berbarengan.
    final previous = _txnTail;
    final completer = Completer<void>();
    _txnTail = completer;
    if (previous != null) await previous.future;
    try {
      return await action(this);
    } finally {
      completer.complete();
    }
  }

  @override
  Future<void> saveCache(String uid, String key, String payload) async {
    _cache[_cacheKey(uid, key)] = payload;
  }

  @override
  Future<String?> readCache(String uid, String key) async =>
      _cache[_cacheKey(uid, key)];

  @override
  Future<void> deleteCache(String uid, String key) async {
    _cache.remove(_cacheKey(uid, key));
  }

  @override
  Future<void> saveSnapshot(
    String uid,
    OfflineSnapshot snapshot,
  ) async {
    await saveCache(uid, 'snapshot', jsonEncode(snapshot.toJson()));
  }

  @override
  Future<OfflineSnapshot?> readSnapshot(String uid) async {
    final payload = await readCache(uid, 'snapshot');
    if (payload == null) return null;
    return OfflineSnapshot.fromJson(jsonDecode(payload) as Map<String, dynamic>);
  }

  @override
  Future<List<QueuedTransaction>> readQueue(
    String uid, {
    bool includePendingDelete = false,
  }) async {
    final list = _outbox.values
        .where(
          (e) =>
              e.accountUid == uid &&
              (includePendingDelete || e.status != QueueStatus.pendingDelete),
        )
        .toList()
      ..sort((a, b) {
        final cmp = a.createdAt.compareTo(b.createdAt);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });
    return list;
  }

  @override
  Future<QueuedTransaction?> getQueued(String uid, String id) async {
    final item = _outbox[id];
    return item != null && item.accountUid == uid ? item : null;
  }

  @override
  Future<void> enqueue({
    required String uid,
    required String id,
    required TransactionType type,
    required int amount,
    required String description,
    required String date,
    required DateTime now,
  }) async {
    _outbox[id] = QueuedTransaction(
      id: id,
      accountUid: uid,
      type: type,
      amount: amount,
      description: description,
      date: date,
      status: QueueStatus.pending,
      attempted: false,
      revision: 1,
      createdAt: now,
      updatedAt: now,
    );
  }

  /// Helper untuk menyiapkan baris antrean dengan status/revisi tertentu.
  void seedQueued(QueuedTransaction item) => _outbox[item.id] = item;

  @override
  Future<int?> markSending(
    String uid,
    String id, {
    required int expectedRevision,
  }) async {
    final current = await getQueued(uid, id);
    if (current == null ||
        current.revision != expectedRevision ||
        !(current.status == QueueStatus.pending ||
            current.status == QueueStatus.failed)) {
      return null;
    }
    _outbox[id] = current.copyWith(
      status: QueueStatus.sending,
      attempted: true,
      revision: expectedRevision + 1,
      clearFailure: true,
      clearFailureReason: true,
      updatedAt: DateTime.now(),
    );
    return expectedRevision + 1;
  }

  @override
  Future<bool> markPending(
    String uid,
    String id, {
    required int expectedRevision,
  }) async {
    final current = await getQueued(uid, id);
    if (current == null ||
        current.revision != expectedRevision ||
        !(current.status == QueueStatus.pending ||
            current.status == QueueStatus.sending)) {
      return false;
    }
    _outbox[id] = current.copyWith(
      status: QueueStatus.pending,
      clearFailure: true,
      clearFailureReason: true,
      updatedAt: DateTime.now(),
    );
    return true;
  }

  @override
  Future<bool> markServerConfirmed(
    String uid,
    String id, {
    required int expectedRevision,
  }) async {
    final current = await getQueued(uid, id);
    if (current == null ||
        current.revision != expectedRevision ||
        current.status != QueueStatus.sending) {
      return false;
    }
    _outbox[id] = current.copyWith(
      status: QueueStatus.pending,
      attempted: true,
      serverConfirmed: true,
      clearFailure: true,
      clearFailureReason: true,
      updatedAt: DateTime.now(),
    );
    return true;
  }

  @override
  Future<bool> markFailed(
    String uid,
    String id, {
    required int expectedRevision,
    required QueueFailureKind kind,
    String? reason,
  }) async {
    final current = await getQueued(uid, id);
    if (current == null ||
        current.revision != expectedRevision ||
        current.status != QueueStatus.sending) {
      return false;
    }
    _outbox[id] = current.copyWith(
      status: QueueStatus.failed,
      failureKind: kind,
      failureReason: reason,
      updatedAt: DateTime.now(),
    );
    return true;
  }

  @override
  Future<bool> updateQueued(
    String uid,
    String id, {
    required int expectedRevision,
    TransactionType? type,
    int? amount,
    String? description,
    String? date,
    String? newId,
    bool resetToPending = false,
    bool clearAttempted = false,
    bool clearServerConfirmed = false,
    DateTime? now,
  }) async {
    return transaction((txn) async {
      final current = await txn.getQueued(uid, id);
      if (current == null ||
          current.revision != expectedRevision ||
          current.isPendingDelete ||
          current.status == QueueStatus.sending ||
          (current.status == QueueStatus.failed && !resetToPending)) {
        return false;
      }
      if (newId != null) {
        if (current.failureKind != QueueFailureKind.conflict) return false;
        if (await txn.getQueued(uid, newId) != null) return false;
      }
      final updated = current.copyWith(
        id: newId,
        type: type,
        amount: amount,
        description: description,
        date: date,
        status: resetToPending ? QueueStatus.pending : null,
        attempted: clearAttempted ? false : null,
        serverConfirmed: clearServerConfirmed ? false : null,
        clearFailure: resetToPending || newId != null,
        clearFailureReason: resetToPending || newId != null,
        revision: expectedRevision + 1,
        updatedAt: now ?? DateTime.now(),
      );
      _outbox.remove(id);
      _outbox[updated.id] = updated;
      return true;
    });
  }

  @override
  Future<bool?> requestDelete(
    String uid,
    String id, {
    int? expectedRevision,
  }) async {
    return transaction((txn) async {
      final current = await txn.getQueued(uid, id);
      if (current == null) return null;
      if (expectedRevision != null && current.revision != expectedRevision) {
        return null;
      }
      if (current.status == QueueStatus.sending) return null;
      if (current.isPendingDelete) return false;
      if (!current.attempted) {
        await txn.removeQueued(uid, id);
        return true;
      }
      _outbox[id] = current.copyWith(
        status: QueueStatus.pendingDelete,
        clearFailure: true,
        clearFailureReason: true,
        revision: current.revision + 1,
        updatedAt: DateTime.now(),
      );
      return false;
    });
  }

  @override
  Future<bool> removeQueued(
    String uid,
    String id, {
    int? expectedRevision,
  }) async {
    final current = await getQueued(uid, id);
    if (current == null) return false;
    if (expectedRevision != null && current.revision != expectedRevision) {
      return false;
    }
    _outbox.remove(id);
    return true;
  }

  @override
  Future<List<QueuedTransaction>> readPendingDelete(String uid) async {
    final list = _outbox.values
        .where((e) => e.accountUid == uid && e.isPendingDelete)
        .toList()
      ..sort((a, b) {
        final cmp = a.createdAt.compareTo(b.createdAt);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });
    return list;
  }

  @override
  Future<int> pendingCount(String uid) async {
    if (pendingCountGate != null) await pendingCountGate!.future;
    if (pendingCountShouldFail) throw StateError('pendingCount gagal');
    return (await readQueue(uid)).length + (await readSavingsQueue(uid)).length;
  }

  @override
  Future<void> resetStaleSending(String uid) async {
    for (final entry in _outbox.entries.toList()) {
      final item = entry.value;
      if (item.accountUid == uid && item.status == QueueStatus.sending) {
        _outbox[entry.key] = item.copyWith(
          status: QueueStatus.pending,
          revision: item.revision + 1,
          updatedAt: DateTime.now(),
        );
      }
    }
  }

  @override
  Future<List<SavingsQueueItem>> readSavingsQueue(
    String uid, {
    bool includePendingDelete = false,
  }) async {
    final list = _savingsOutbox.values
        .where(
          (e) =>
              e.accountUid == uid &&
              (includePendingDelete || e.status != QueueStatus.pendingDelete),
        )
        .toList()
      ..sort((a, b) {
        final cmp = a.seq.compareTo(b.seq);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });
    return list;
  }

  @override
  Future<SavingsQueueItem?> getQueuedSavings(String uid, String id) async {
    final item = _savingsOutbox[id];
    return item != null && item.accountUid == uid ? item : null;
  }

  @override
  Future<SavingsQueueItem> enqueueSavings({
    required String uid,
    required String id,
    required SavingsOperation operation,
    required String targetId,
    required Map<String, dynamic> payload,
    required DateTime now,
    String? entryId,
    bool attempted = false,
  }) async {
    final item = SavingsQueueItem(
      id: id,
      accountUid: uid,
      operation: operation,
      targetId: targetId,
      entryId: entryId,
      payload: payload,
      status: QueueStatus.pending,
      attempted: attempted,
      revision: 1,
      seq: ++_savingsSeq,
      createdAt: now,
      updatedAt: now,
    );
    _savingsOutbox[id] = item;
    return item;
  }

  /// Helper untuk menyiapkan baris antrean tabungan dengan status/revisi tertentu.
  void seedSavings(SavingsQueueItem item) {
    _savingsOutbox[item.id] = item;
    if (item.seq > _savingsSeq) _savingsSeq = item.seq;
  }

  @override
  Future<int?> markSavingsSending(
    String uid,
    String id, {
    required int expectedRevision,
  }) async {
    final current = await getQueuedSavings(uid, id);
    if (current == null ||
        current.revision != expectedRevision ||
        !(current.status == QueueStatus.pending ||
            current.status == QueueStatus.failed)) {
      return null;
    }
    _savingsOutbox[id] = current.copyWith(
      status: QueueStatus.sending,
      attempted: true,
      revision: expectedRevision + 1,
      clearFailure: true,
      clearFailureReason: true,
      updatedAt: DateTime.now(),
    );
    return expectedRevision + 1;
  }

  @override
  Future<bool> markSavingsPending(
    String uid,
    String id, {
    required int expectedRevision,
  }) async {
    final current = await getQueuedSavings(uid, id);
    if (current == null ||
        current.revision != expectedRevision ||
        !(current.status == QueueStatus.pending ||
            current.status == QueueStatus.sending)) {
      return false;
    }
    _savingsOutbox[id] = current.copyWith(
      status: QueueStatus.pending,
      clearFailure: true,
      clearFailureReason: true,
      updatedAt: DateTime.now(),
    );
    return true;
  }

  @override
  Future<bool> markSavingsServerConfirmed(
    String uid,
    String id, {
    required int expectedRevision,
  }) async {
    final current = await getQueuedSavings(uid, id);
    if (current == null ||
        current.revision != expectedRevision ||
        current.status != QueueStatus.sending) {
      return false;
    }
    _savingsOutbox[id] = current.copyWith(
      status: QueueStatus.pending,
      attempted: true,
      serverConfirmed: true,
      clearFailure: true,
      clearFailureReason: true,
      updatedAt: DateTime.now(),
    );
    return true;
  }

  @override
  Future<bool> markSavingsFailed(
    String uid,
    String id, {
    required int expectedRevision,
    required SavingsFailureCode kind,
    String? reason,
  }) async {
    final current = await getQueuedSavings(uid, id);
    if (current == null ||
        current.revision != expectedRevision ||
        current.status != QueueStatus.sending) {
      return false;
    }
    _savingsOutbox[id] = current.copyWith(
      status: QueueStatus.failed,
      failureCode: kind,
      failureReason: reason,
      updatedAt: DateTime.now(),
    );
    return true;
  }

  @override
  Future<bool> updateQueuedSavings(
    String uid,
    String id, {
    required int expectedRevision,
    Map<String, dynamic>? payload,
    String? newId,
    bool resetToPending = false,
    bool clearAttempted = false,
    bool clearServerConfirmed = false,
    DateTime? now,
  }) async {
    return transaction((txn) async {
      final current = await txn.getQueuedSavings(uid, id);
      if (current == null ||
          current.revision != expectedRevision ||
          current.isPendingDelete ||
          current.status == QueueStatus.sending ||
          (current.status == QueueStatus.failed && !resetToPending)) {
        return false;
      }
      if (newId != null) {
        if (current.failureCode != SavingsFailureCode.idConflict) return false;
        if (await txn.getQueuedSavings(uid, newId) != null) return false;
      }
      final updated = current.copyWith(
        id: newId,
        payload: payload,
        status: resetToPending ? QueueStatus.pending : null,
        attempted: clearAttempted ? false : null,
        serverConfirmed: clearServerConfirmed ? false : null,
        clearFailure: resetToPending || newId != null,
        clearFailureReason: resetToPending || newId != null,
        revision: expectedRevision + 1,
        updatedAt: now ?? DateTime.now(),
      );
      _savingsOutbox.remove(id);
      _savingsOutbox[updated.id] = updated;
      return true;
    });
  }

  @override
  Future<bool?> requestDeleteSavings(
    String uid,
    String id, {
    int? expectedRevision,
  }) async {
    return transaction((txn) async {
      final current = await txn.getQueuedSavings(uid, id);
      if (current == null) return null;
      if (expectedRevision != null && current.revision != expectedRevision) {
        return null;
      }
      if (current.status == QueueStatus.sending) return null;
      if (current.isPendingDelete) return false;
      if (!current.attempted) {
        await txn.removeQueuedSavings(uid, id);
        return true;
      }
      _savingsOutbox[id] = current.copyWith(
        status: QueueStatus.pendingDelete,
        clearFailure: true,
        clearFailureReason: true,
        revision: current.revision + 1,
        updatedAt: DateTime.now(),
      );
      return false;
    });
  }

  @override
  Future<bool> removeQueuedSavings(
    String uid,
    String id, {
    int? expectedRevision,
  }) async {
    final current = await getQueuedSavings(uid, id);
    if (current == null) return false;
    if (expectedRevision != null && current.revision != expectedRevision) {
      return false;
    }
    _savingsOutbox.remove(id);
    return true;
  }

  @override
  Future<List<SavingsQueueItem>> readSavingsPendingDelete(String uid) async {
    final list = _savingsOutbox.values
        .where((e) => e.accountUid == uid && e.isPendingDelete)
        .toList()
      ..sort((a, b) {
        final cmp = a.seq.compareTo(b.seq);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });
    return list;
  }

  @override
  Future<void> resetStaleSavingsSending(String uid) async {
    for (final entry in _savingsOutbox.entries.toList()) {
      final item = entry.value;
      if (item.accountUid == uid && item.status == QueueStatus.sending) {
        _savingsOutbox[entry.key] = item.copyWith(
          status: QueueStatus.pending,
          revision: item.revision + 1,
          updatedAt: DateTime.now(),
        );
      }
    }
  }

  @override
  Future<void> clearAccount(String uid) async {
    await transaction((txn) async {
      _cache.removeWhere((key, _) => key.startsWith('$uid|'));
      _outbox.removeWhere((_, item) => item.accountUid == uid);
      _savingsOutbox.removeWhere((_, item) => item.accountUid == uid);
    });
  }
}

class TransactionsListCall {
  const TransactionsListCall({this.uid, this.type, this.limit, this.cursor});

  final String? uid;
  final TransactionType? type;
  final int? limit;
  final String? cursor;
}

class GatedRequest {
  GatedRequest(this.gate, {this.where, this.persistent = false});

  final Completer<void> gate;
  final bool Function(TransactionsListCall call)? where;
  final bool persistent;
}

class FakeTransactionsApi implements TransactionsApi {
  FakeTransactionsApi(this._auth);

  final FakeAuthGateway _auth;
  final List<String> calls = [];
  final Map<String, List<TransactionItem>> _itemsByUid = {};
  final Map<String, String> _idOwner = {};
  final Queue<Completer<void>> summaryGates = Queue<Completer<void>>();
  final Queue<GatedRequest> listGates = Queue<GatedRequest>();
  int _sequence = 0;

  String? getSummaryErrorCode;
  int totalSavings = 0;
  String? listErrorCode;
  String? createErrorCode;
  String? Function(String? id)? createErrorCodeFor;
  String? updateErrorCode;
  String? deleteErrorCode;
  String? statisticsErrorCode;
  String? Function(String month)? statisticsErrorCodeFor;
  Completer<void>? createGate;
  Completer<void>? statisticsGate;
  Completer<void>? nextStatisticsGate;
  TransactionStatistics? statisticsNextResponse;

  String get _uid {
    final user = _auth.currentFakeUser;
    if (user == null) throw const BackendFailure(401);
    return user.uid;
  }

  List<TransactionItem> _items(String uid) =>
      _itemsByUid.putIfAbsent(uid, () => []);

  void seed(String uid, List<TransactionItem> items) {
    _itemsByUid[uid] = List<TransactionItem>.from(items);
    for (final item in items) {
      _idOwner[item.id] = uid;
    }
  }

  List<TransactionItem> itemsOf(String uid) => List.unmodifiable(_items(uid));

  /// Menyiapkan catatan milik `ownerUid` dengan `id` tertentu untuk menguji
  /// idempotensi (200) atau kepemilikan ID oleh akun lain (409).
  void seedWithId(String ownerUid, TransactionItem item) {
    _items(ownerUid).add(item);
    _idOwner[item.id] = ownerUid;
  }

  List<TransactionItem> _sorted(String uid, TransactionType? type) {
    final list = _items(uid).where((e) => type == null || e.type == type).toList();
    list.sort((a, b) {
      final dateCmp = b.date.compareTo(a.date);
      if (dateCmp != 0) return dateCmp;
      final createdCmp = b.createdAt.compareTo(a.createdAt);
      if (createdCmp != 0) return createdCmp;
      return b.id.compareTo(a.id);
    });
    return list;
  }

  @override
  Future<TransactionSummary> getSummary() async {
    calls.add('GET /transactions/summary');
    final uid = _uid;
    if (summaryGates.isNotEmpty) {
      await summaryGates.removeFirst().future;
    }
    if (getSummaryErrorCode != null) {
      throw BackendFailure(int.tryParse(getSummaryErrorCode!));
    }
    var income = 0;
    var expense = 0;
    for (final item in _items(uid)) {
      if (item.isIncome) {
        income += item.amount;
      } else {
        expense += item.amount;
      }
    }
    return TransactionSummary(
      totalIncome: income,
      totalExpense: expense,
      totalSavings: totalSavings,
      balance: income - expense - totalSavings,
    );
  }

  @override
  Future<TransactionPage> listTransactions({
    TransactionType? type,
    int limit = 20,
    String? cursor,
  }) async {
    calls.add(
      'GET /transactions?type=${type?.apiValue ?? 'all'}&limit=$limit'
      '${cursor == null ? '' : '&cursor=$cursor'}',
    );
    final uid = _uid;
    for (final entry in listGates.toList()) {
      if (entry.where == null ||
          entry.where!(
            TransactionsListCall(
              uid: uid,
              type: type,
              limit: limit,
              cursor: cursor,
            ),
          )) {
        if (!entry.persistent) listGates.remove(entry);
        await entry.gate.future;
        break;
      }
    }
    if (listErrorCode != null) {
      throw BackendFailure(int.tryParse(listErrorCode!));
    }
    final all = _sorted(uid, type);
    var start = 0;
    if (cursor != null) {
      start = int.tryParse(utf8.decode(base64Url.decode(cursor))) ?? 0;
    }
    final end = (start + limit).clamp(0, all.length);
    final page = start >= all.length
        ? <TransactionItem>[]
        : all.sublist(start, end);
    final next = end < all.length
        ? base64Url.encode(utf8.encode('$end'))
        : null;
    return TransactionPage(items: page, nextCursor: next);
  }

  @override
  Future<TransactionItem> createTransaction({
    required TransactionType type,
    required int amount,
    required String description,
    required String date,
    String? id,
  }) async {
    calls.add('POST /transactions');
    if (createGate != null) await createGate!.future;
    final errorCode = createErrorCodeFor?.call(id) ?? createErrorCode;
    if (errorCode != null) {
      throw BackendFailure(int.tryParse(errorCode));
    }
    final uid = _uid;
    if (id != null) {
      final owner = _idOwner[id];
      if (owner != null) {
        if (owner != uid) throw const BackendFailure(409);
        final existing = _items(uid).where((e) => e.id == id).firstOrNull;
        if (existing != null) return existing; // 200 idempoten
      }
    }
    final item = TransactionItem(
      id: id ?? 'tx-${++_sequence}',
      type: type,
      amount: amount,
      description: description,
      date: date,
      createdAt: DateTime.now().add(Duration(microseconds: ++_sequence)),
    );
    _items(uid).add(item);
    _idOwner[item.id] = uid;
    return item;
  }

  @override
  Future<TransactionItem> updateTransaction({
    required String id,
    TransactionType? type,
    int? amount,
    String? description,
    String? date,
  }) async {
    calls.add('PATCH /transactions/$id');
    if (updateErrorCode != null) {
      throw BackendFailure(int.tryParse(updateErrorCode!));
    }
    final list = _items(_uid);
    final index = list.indexWhere((e) => e.id == id);
    if (index < 0) throw const BackendFailure(404);
    final old = list[index];
    final updated = TransactionItem(
      id: old.id,
      type: type ?? old.type,
      amount: amount ?? old.amount,
      description: description ?? old.description,
      date: date ?? old.date,
      createdAt: old.createdAt,
    );
    list[index] = updated;
    return updated;
  }

  @override
  Future<void> deleteTransaction(String id) async {
    calls.add('DELETE /transactions/$id');
    if (deleteErrorCode != null) {
      throw BackendFailure(int.tryParse(deleteErrorCode!));
    }
    final list = _items(_uid);
    final index = list.indexWhere((e) => e.id == id);
    if (index < 0) throw const BackendFailure(404);
    list.removeAt(index);
    _idOwner.remove(id);
  }

  @override
  Future<TransactionStatistics> getStatistics({
    required String month,
    required String today,
  }) async {
    calls.add('GET /transactions/statistics?month=$month&today=$today');
    final oneShotGate = nextStatisticsGate;
    nextStatisticsGate = null;
    final scripted = statisticsNextResponse;
    statisticsNextResponse = null;
    if (oneShotGate != null) await oneShotGate.future;
    if (statisticsGate != null) await statisticsGate!.future;
    if (scripted != null) return scripted;
    final uid = _uid;
    final errorCode = statisticsErrorCodeFor?.call(month) ?? statisticsErrorCode;
    if (errorCode != null) {
      throw BackendFailure(int.tryParse(errorCode));
    }
    if (month.compareTo(monthOfDate(today)) > 0) {
      throw const BackendFailure(400);
    }

    final selectedFrom = monthStart(month);
    final selectedTo = month == monthOfDate(today) ? today : monthEnd(month);
    final threeFrom = monthStart(shiftMonth(month, -2));
    final threeTo = selectedTo;
    final eligible =
        _items(uid).where((e) => e.date.compareTo(today) <= 0).toList();

    String? firstDate;
    for (final item in eligible) {
      if (firstDate == null || item.date.compareTo(firstDate) < 0) {
        firstDate = item.date;
      }
    }

    var selectedIncome = 0;
    var selectedExpense = 0;
    var threeIncome = 0;
    var threeExpense = 0;
    final top = <TransactionItem>[];
    for (final item in eligible) {
      if (item.date.compareTo(selectedFrom) >= 0 &&
          item.date.compareTo(selectedTo) <= 0) {
        if (item.isIncome) {
          selectedIncome += item.amount;
        } else {
          selectedExpense += item.amount;
        }
        if (item.type == TransactionType.expense) top.add(item);
      }
      if (item.date.compareTo(threeFrom) >= 0 &&
          item.date.compareTo(threeTo) <= 0) {
        if (item.isIncome) {
          threeIncome += item.amount;
        } else {
          threeExpense += item.amount;
        }
      }
    }
    top.sort((a, b) {
      final amountCmp = b.amount.compareTo(a.amount);
      if (amountCmp != 0) return amountCmp;
      final dateCmp = b.date.compareTo(a.date);
      if (dateCmp != 0) return dateCmp;
      final createdCmp = b.createdAt.compareTo(a.createdAt);
      if (createdCmp != 0) return createdCmp;
      return b.id.compareTo(a.id);
    });

    return TransactionStatistics(
      month: month,
      today: today,
      firstTransactionDate: firstDate,
      selected: StatisticsSelected(
        from: selectedFrom,
        to: selectedTo,
        totalIncome: selectedIncome,
        totalExpense: selectedExpense,
      ),
      weekDivisor: weekDivisorForMonth(month, today),
      threeMonths: StatisticsThreeMonths(
        from: threeFrom,
        to: threeTo,
        totalIncome: threeIncome,
        totalExpense: threeExpense,
        divisor: clampMonthDivisor(firstDate, month),
      ),
      topExpenses: top
          .take(3)
          .map(
            (e) => StatisticsTopExpense(
              id: e.id,
              description: e.description,
              amount: e.amount,
              date: e.date,
            ),
          )
          .toList(),
    );
  }
}

/// Fake [SavingsApi] yang mengikuti kontrak `/savings` di README backend,
/// termasuk idempotensi UUID, `409 ID_CONFLICT`, `409 INSUFFICIENT_SAVINGS`,
/// `404`, cascade hapus target, dan urutan sort halaman.
class FakeSavingsApi implements SavingsApi {
  FakeSavingsApi(this._auth);

  final FakeAuthGateway _auth;
  final List<String> calls = [];
  final Map<String, List<SavingsTarget>> _targetsByUid = {};
  final Map<String, List<SavingsEntry>> _entriesByUid = {};
  final Map<String, String> _idOwner = {};
  int _sequence = 0;

  String? getTargetsErrorCode;
  String? createTargetErrorCode;
  String? updateTargetErrorCode;
  String? deleteTargetErrorCode;
  String? listEntriesErrorCode;
  String? createEntryErrorCode;
  String? deleteEntryErrorCode;
  BackendFailure? Function(String call, String id)? failureFor;
  Completer<void>? createEntryGate;

  String get _uid {
    final user = _auth.currentFakeUser;
    if (user == null) throw const BackendFailure(401);
    return user.uid;
  }

  List<SavingsTarget> _targets(String uid) =>
      _targetsByUid.putIfAbsent(uid, () => []);

  List<SavingsEntry> _entries(String uid) =>
      _entriesByUid.putIfAbsent(uid, () => []);

  BackendFailure? _check(String call, String id) {
    final override = failureFor?.call(call, id);
    if (override != null) return override;
    final code = switch (call) {
      'GET /savings/targets' => getTargetsErrorCode,
      'POST /savings/targets' => createTargetErrorCode,
      'PATCH /savings/targets' => updateTargetErrorCode,
      'DELETE /savings/targets' => deleteTargetErrorCode,
      'GET /savings/targets/:id/entries' => listEntriesErrorCode,
      'POST /savings/targets/:id/entries' => createEntryErrorCode,
      'DELETE /savings/entries' => deleteEntryErrorCode,
      _ => null,
    };
    return code == null ? null : BackendFailure(int.tryParse(code));
  }

  void seedTarget(String uid, SavingsTarget target) {
    _targets(uid).removeWhere((e) => e.id == target.id);
    _targets(uid).add(target);
    _idOwner[target.id] = uid;
  }

  void seedEntry(String uid, SavingsEntry entry) {
    _entries(uid).removeWhere((e) => e.id == entry.id);
    _entries(uid).add(entry);
    _idOwner[entry.id] = uid;
  }

  List<SavingsTarget> targetsOf(String uid) {
    final list = _targets(uid).map((t) => t.copyWith(
          savedAmount: savedAmountOf(uid, t.id),
        )).toList();
    list.sort((a, b) {
      final cmp = b.createdAt.compareTo(a.createdAt);
      return cmp != 0 ? cmp : b.id.compareTo(a.id);
    });
    return List.unmodifiable(list);
  }

  List<SavingsEntry> entriesOf(String uid, String targetId) {
    final list = _entries(uid).where((e) => e.targetId == targetId).toList();
    list.sort((a, b) {
      final dateCmp = b.date.compareTo(a.date);
      if (dateCmp != 0) return dateCmp;
      final createdCmp = b.createdAt.compareTo(a.createdAt);
      if (createdCmp != 0) return createdCmp;
      return b.id.compareTo(a.id);
    });
    return List.unmodifiable(list);
  }

  int savedAmountOf(String uid, String targetId) {
    var sum = 0;
    for (final entry in _entries(uid)) {
      if (entry.targetId == targetId) sum += entry.signedAmount;
    }
    return sum;
  }

  @override
  Future<List<SavingsTarget>> getTargets() async {
    calls.add('GET /savings/targets');
    final uid = _uid;
    final error = _check('GET /savings/targets', '');
    if (error != null) throw error;
    return targetsOf(uid);
  }

  @override
  Future<SavingsTarget> createTarget({
    required String name,
    required int targetAmount,
    String? id,
  }) async {
    calls.add('POST /savings/targets');
    final uid = _uid;
    final error = _check('POST /savings/targets', id ?? '');
    if (error != null) throw error;
    if (id != null) {
      final owner = _idOwner[id];
      if (owner != null) {
        if (owner != uid) {
          throw const BackendFailure(409, 'ID_CONFLICT', 'Conflict');
        }
        final existing = _targets(uid).where((e) => e.id == id).firstOrNull;
        if (existing != null) {
          return existing.copyWith(savedAmount: savedAmountOf(uid, existing.id));
        }
      }
    }
    if (name.trim().isEmpty || name.trim().length > 50 || targetAmount <= 0) {
      throw const BackendFailure(400, null, 'Invalid target');
    }
    final target = SavingsTarget(
      id: id ?? 'target-${++_sequence}',
      name: name.trim(),
      targetAmount: targetAmount,
      savedAmount: 0,
      createdAt: DateTime.now().add(Duration(microseconds: ++_sequence)),
    );
    _targets(uid).add(target);
    _idOwner[target.id] = uid;
    return target;
  }

  @override
  Future<SavingsTarget> updateTarget(
    String id, {
    String? name,
    int? targetAmount,
  }) async {
    calls.add('PATCH /savings/targets/$id');
    final uid = _uid;
    final error = _check('PATCH /savings/targets', id);
    if (error != null) throw error;
    final list = _targets(uid);
    final index = list.indexWhere((e) => e.id == id);
    if (index < 0) throw const BackendFailure(404);
    final old = list[index];
    final updated = old.copyWith(
      name: name?.trim() ?? old.name,
      targetAmount: targetAmount ?? old.targetAmount,
    );
    list[index] = updated;
    return updated.copyWith(savedAmount: savedAmountOf(uid, id));
  }

  @override
  Future<void> deleteTarget(String id) async {
    calls.add('DELETE /savings/targets/$id');
    final uid = _uid;
    final error = _check('DELETE /savings/targets', id);
    if (error != null) throw error;
    final list = _targets(uid);
    final index = list.indexWhere((e) => e.id == id);
    if (index < 0) throw const BackendFailure(404);
    list.removeAt(index);
    final removedEntries = _entries(uid).where((e) => e.targetId == id).toList();
    for (final entry in removedEntries) {
      _entries(uid).remove(entry);
      _idOwner.remove(entry.id);
    }
    _idOwner.remove(id);
  }

  @override
  Future<SavingsEntryPage> listEntries(
    String targetId, {
    int limit = 20,
    String? cursor,
  }) async {
    calls.add(
      'GET /savings/targets/$targetId/entries?limit=$limit'
      '${cursor == null ? '' : '&cursor=$cursor'}',
    );
    final uid = _uid;
    final error = _check('GET /savings/targets/:id/entries', targetId);
    if (error != null) throw error;
    if (!_targets(uid).any((e) => e.id == targetId)) {
      throw const BackendFailure(404);
    }
    final all = entriesOf(uid, targetId);
    var start = 0;
    if (cursor != null) {
      start = int.tryParse(utf8.decode(base64Url.decode(cursor))) ?? 0;
    }
    final end = (start + limit).clamp(0, all.length);
    final page = start >= all.length ? <SavingsEntry>[] : all.sublist(start, end);
    final next = end < all.length
        ? base64Url.encode(utf8.encode('$end'))
        : null;
    return SavingsEntryPage(items: page, nextCursor: next);
  }

  @override
  Future<SavingsEntry> createEntry(
    String targetId, {
    required SavingsEntryType type,
    required int amount,
    required String note,
    required String date,
    String? id,
  }) async {
    calls.add('POST /savings/targets/$targetId/entries');
    final uid = _uid;
    final error = _check('POST /savings/targets/:id/entries', id ?? '');
    if (error != null) throw error;
    if (createEntryGate != null) await createEntryGate!.future;
    if (!_targets(uid).any((e) => e.id == targetId)) {
      throw const BackendFailure(404);
    }
    if (id != null) {
      final owner = _idOwner[id];
      if (owner != null) {
        if (owner != uid) {
          throw const BackendFailure(409, 'ID_CONFLICT', 'Conflict');
        }
        final existing = _entries(uid).where((e) => e.id == id).firstOrNull;
        if (existing != null) return existing; // 200 replay milik sendiri
      }
    }
    if (amount <= 0 || note.trim().length > 100) {
      throw const BackendFailure(400, null, 'Invalid entry');
    }
    if (type == SavingsEntryType.withdraw &&
        amount > savedAmountOf(uid, targetId)) {
      throw const BackendFailure(
        409,
        'INSUFFICIENT_SAVINGS',
        'Insufficient savings balance',
      );
    }
    final entry = SavingsEntry(
      id: id ?? 'entry-${++_sequence}',
      targetId: targetId,
      type: type,
      amount: amount,
      note: note.trim(),
      date: date,
      createdAt: DateTime.now().add(Duration(microseconds: ++_sequence)),
    );
    _entries(uid).add(entry);
    _idOwner[entry.id] = uid;
    return entry;
  }

  @override
  Future<void> deleteEntry(String id) async {
    calls.add('DELETE /savings/entries/$id');
    final uid = _uid;
    final error = _check('DELETE /savings/entries', id);
    if (error != null) throw error;
    final list = _entries(uid);
    final index = list.indexWhere((e) => e.id == id);
    if (index < 0) throw const BackendFailure(404);
    final entry = list[index];
    if (!_targets(uid).any((e) => e.id == entry.targetId)) {
      throw const BackendFailure(404);
    }
    if (entry.type == SavingsEntryType.deposit &&
        entry.amount > savedAmountOf(uid, entry.targetId)) {
      throw const BackendFailure(
        409,
        'INSUFFICIENT_SAVINGS',
        'Insufficient savings balance',
      );
    }
    list.removeAt(index);
    _idOwner.remove(id);
  }
}


class FakeAppVersionInfoReader implements AppVersionInfoReader {
  FakeAppVersionInfoReader({this.version = '1.0.0', this.buildNumber = '1'});
  final String version;
  final String buildNumber;

  @override
  Future<AppVersionInfo> read() async =>
      AppVersionInfo(version: version, buildNumber: buildNumber);
}

class FakeUpdateInstaller implements UpdateInstaller {
  bool canInstallResult = true;
  String? installError;
  final List<String> calls = [];
  String? lastInstalledPath;
  String? lastOpenedUrl;

  @override
  Future<bool> canInstall() async {
    calls.add('canInstall');
    return canInstallResult;
  }

  @override
  Future<void> installApk(String path) async {
    calls.add('installApk');
    lastInstalledPath = path;
    if (installError != null) throw UpdateInstallException(installError!);
  }

  @override
  Future<void> openDownloadInBrowser(String url) async {
    calls.add('openBrowser');
    lastOpenedUrl = url;
  }

  @override
  Future<void> openInstallSettings() async {
    calls.add('openInstallSettings');
  }
}

class FakeGithubReleaseApi extends GithubReleaseApi {
  FakeGithubReleaseApi() : super(Dio());

  ReleaseCheckResult result = const ReleaseCheckResult.upToDate();
  Object? fetchError;
  Object? downloadError;
  Duration downloadDelay = Duration.zero;
  void Function(int received, int total)? lastOnProgress;
  CancelToken? lastCancelToken;
  final List<String> calls = [];
  int downloadCalls = 0;

  @override
  Future<ReleaseCheckResult> fetchLatestRelease({
    required String installedVersion,
  }) async {
    calls.add('fetchLatestRelease:$installedVersion');
    if (fetchError != null) throw fetchError!;
    return result;
  }

  @override
  Future<void> downloadApk({
    required String url,
    required String savePath,
    CancelToken? cancelToken,
    void Function(int received, int total)? onReceiveProgress,
  }) async {
    downloadCalls++;
    calls.add('downloadApk');
    lastCancelToken = cancelToken;
    lastOnProgress = onReceiveProgress;
    onReceiveProgress?.call(10, 100);
    if (downloadDelay > Duration.zero) {
      // Test-friendly: tunggu sampai dibatalkan, tanpa timer periodik.
      if (cancelToken == null) {
        await Completer<void>().future;
      } else if (!cancelToken.isCancelled) {
        final completer = Completer<void>();
        cancelToken.whenCancel.then((_) {
          if (!completer.isCompleted) completer.complete();
        });
        await completer.future;
      }
      throw DioException(
        requestOptions: RequestOptions(path: url),
        type: DioExceptionType.cancel,
      );
    }
    if (cancelToken?.isCancelled == true) {
      throw DioException(
        requestOptions: RequestOptions(path: url),
        type: DioExceptionType.cancel,
      );
    }
    if (downloadError != null) {
      final e = downloadError!;
      if (e is DioException) throw e;
      if (e is Exception) throw e;
      throw Exception(e.toString());
    }
    onReceiveProgress?.call(100, 100);
    final file = File(savePath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(List<int>.filled(100, 1));
  }
}

class FakeReminderNotificationGateway implements ReminderNotificationGateway {
  FakeReminderNotificationGateway({
    ReminderPermissionStatus initialStatus = ReminderPermissionStatus.granted,
    this.nextRequestStatus,
    this.launchPayload,
  }) : permissionStatus = initialStatus;

  ReminderPermissionStatus permissionStatus;
  ReminderPermissionStatus? nextRequestStatus;
  String? launchPayload;

  bool initializeCalled = false;
  final List<String> calls = [];
  final List<DailyReminderRequest> scheduled = [];
  void Function(ReminderTapEvent event)? onTap;

  @override
  Future<void> initialize({
    required void Function(ReminderTapEvent event) onTap,
  }) async {
    initializeCalled = true;
    this.onTap = onTap;
    calls.add('initialize');
  }

  @override
  Future<ReminderPermissionStatus> getPermissionStatus() async {
    calls.add('getPermissionStatus');
    return permissionStatus;
  }

  @override
  Future<ReminderPermissionStatus> requestPermission() async {
    calls.add('requestPermission');
    permissionStatus = nextRequestStatus ?? ReminderPermissionStatus.granted;
    nextRequestStatus = null;
    return permissionStatus;
  }

  @override
  Future<void> scheduleDaily(DailyReminderRequest request) async {
    calls.add('scheduleDaily:${request.id}:${request.hour}:${request.minute}:${request.body}');
    scheduled.removeWhere((item) => item.id == request.id);
    scheduled.add(request);
  }

  @override
  Future<void> cancel(int id) async {
    calls.add('cancel:$id');
    scheduled.removeWhere((item) => item.id == id);
  }

  @override
  Future<void> cancelAll() async {
    calls.add('cancelAll');
    scheduled.clear();
  }

  @override
  Future<String?> getLaunchPayload() async {
    calls.add('getLaunchPayload');
    return launchPayload;
  }
}
