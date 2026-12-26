import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:sukutumbuh_mobile/features/auth/data/auth_gateway.dart';
import 'package:sukutumbuh_mobile/features/home/data/profile_api.dart';
import 'package:sukutumbuh_mobile/features/home/models/profile.dart';
import 'package:sukutumbuh_mobile/features/transactions/data/transactions_api.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction_page.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction_summary.dart';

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

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async {
    calls.add(forceRefresh ? 'getIdToken(force)' : 'getIdToken');
    return 'fake-token-$uid';
  }

  @override
  Future<void> updateDisplayName(String? name) async {
    calls.add('updateDisplayName:$name');
    displayName = name;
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
  String? sendResetErrorCode;
  String? reauthenticateErrorCode;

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
  Future<void> sendPasswordResetEmail({required String email}) async {
    calls.add('sendPasswordResetEmail');
    if (sendResetErrorCode != null) throw AuthFailure(sendResetErrorCode!);
  }

  @override
  Future<void> reauthenticate({
    required String email,
    required String password,
  }) async {
    calls.add('reauthenticate');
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

class FakeProfileApi implements ProfileApi {
  FakeProfileApi(this._auth);

  final FakeAuthGateway _auth;
  final List<String> calls = [];
  final Map<String, Profile> profiles = {};

  String? getMeErrorCode;
  String? patchNameErrorCode;
  String? deleteMeErrorCode;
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
  final Queue<Completer<void>> summaryGates = Queue<Completer<void>>();
  final Queue<GatedRequest> listGates = Queue<GatedRequest>();
  int _sequence = 0;

  String? getSummaryErrorCode;
  String? listErrorCode;
  String? createErrorCode;
  String? updateErrorCode;
  String? deleteErrorCode;
  Completer<void>? createGate;

  String get _uid {
    final user = _auth.currentFakeUser;
    if (user == null) throw const BackendFailure(401);
    return user.uid;
  }

  List<TransactionItem> _items(String uid) =>
      _itemsByUid.putIfAbsent(uid, () => []);

  void seed(String uid, List<TransactionItem> items) {
    _itemsByUid[uid] = List<TransactionItem>.from(items);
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
      balance: income - expense,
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
  }) async {
    calls.add('POST /transactions');
    if (createGate != null) await createGate!.future;
    if (createErrorCode != null) {
      throw BackendFailure(int.tryParse(createErrorCode!));
    }
    final uid = _uid;
    final item = TransactionItem(
      id: 'tx-${++_sequence}',
      type: type,
      amount: amount,
      description: description,
      date: date,
      createdAt: DateTime.now().add(Duration(microseconds: _sequence)),
    );
    _items(uid).add(item);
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
  }
}
