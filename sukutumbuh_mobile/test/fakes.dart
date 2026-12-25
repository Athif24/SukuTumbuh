import 'dart:async';

import 'package:sukutumbuh_mobile/features/auth/data/auth_gateway.dart';
import 'package:sukutumbuh_mobile/features/home/data/profile_api.dart';
import 'package:sukutumbuh_mobile/features/home/models/profile.dart';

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
