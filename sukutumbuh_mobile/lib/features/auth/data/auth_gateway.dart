import 'package:firebase_auth/firebase_auth.dart';

/// Abstraksi minimum FirebaseAuth agar alur & test tidak bergantung pada
/// inisialisasi plugin native.
abstract class AppAuthUser {
  String get uid;
  String? get email;
  String? get displayName;

  Future<String?> getIdToken([bool forceRefresh = false]);
  Future<void> updateDisplayName(String? displayName);
  Future<void> updatePassword(String newPassword);
  Future<void> delete();
}

abstract class AuthGateway {
  Stream<AppAuthUser?> authStateChanges();
  AppAuthUser? get currentUser;

  Future<AppAuthUser> signIn({
    required String email,
    required String password,
  });

  Future<AppAuthUser> register({
    required String email,
    required String password,
  });

  Future<void> sendPasswordResetEmail({required String email});

  Future<void> reauthenticate({
    required String email,
    required String password,
  });

  Future<void> signOut();
}

class AuthFailure implements Exception {
  const AuthFailure(this.code);

  final String code;
}

class BackendFailure implements Exception {
  const BackendFailure([
    this.statusCode,
    this.errorCode,
    this.errorMessage,
  ]);

  final int? statusCode;
  /// Kode error dari body JSON backend (mis. `ID_CONFLICT`,
  /// `INSUFFICIENT_SAVINGS`). Dipakai untuk membedakan 409 pada antrean.
  final String? errorCode;
  final String? errorMessage;
}

class AccountDeleteFailure implements Exception {
  const AccountDeleteFailure(this.message);

  final String message;
}

class FirebaseAuthUser implements AppAuthUser {
  FirebaseAuthUser(this._user);

  final User _user;

  @override
  String get uid => _user.uid;

  @override
  String? get email => _user.email;

  @override
  String? get displayName => _user.displayName;

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) =>
      _user.getIdToken(forceRefresh);

  @override
  Future<void> updateDisplayName(String? displayName) =>
      _user.updateDisplayName(displayName);

  @override
  Future<void> updatePassword(String newPassword) async {
    try {
      await _user.updatePassword(newPassword);
    } on FirebaseAuthException catch (e) {
      throw AuthFailure(e.code);
    }
  }

  @override
  Future<void> delete() => _user.delete();
}

class FirebaseAuthGateway implements AuthGateway {
  FirebaseAuthGateway(this._firebaseAuth);

  final FirebaseAuth _firebaseAuth;

  @override
  Stream<AppAuthUser?> authStateChanges() => _firebaseAuth
      .authStateChanges()
      .map((user) => user == null ? null : FirebaseAuthUser(user));

  @override
  AppAuthUser? get currentUser {
    final user = _firebaseAuth.currentUser;
    return user == null ? null : FirebaseAuthUser(user);
  }

  @override
  Future<AppAuthUser> signIn({
    required String email,
    required String password,
  }) async {
    try {
      final credential = await _firebaseAuth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      return FirebaseAuthUser(credential.user!);
    } on FirebaseAuthException catch (e) {
      throw AuthFailure(e.code);
    }
  }

  @override
  Future<AppAuthUser> register({
    required String email,
    required String password,
  }) async {
    try {
      final credential = await _firebaseAuth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
      return FirebaseAuthUser(credential.user!);
    } on FirebaseAuthException catch (e) {
      throw AuthFailure(e.code);
    }
  }

  @override
  Future<void> sendPasswordResetEmail({required String email}) async {
    try {
      await _firebaseAuth.sendPasswordResetEmail(email: email);
    } on FirebaseAuthException catch (e) {
      throw AuthFailure(e.code);
    }
  }

  @override
  Future<void> reauthenticate({
    required String email,
    required String password,
  }) async {
    try {
      final user = _firebaseAuth.currentUser;
      if (user == null) throw const AuthFailure('requires-recent-login');
      final credential = EmailAuthProvider.credential(
        email: email,
        password: password,
      );
      await user.reauthenticateWithCredential(credential);
    } on FirebaseAuthException catch (e) {
      throw AuthFailure(e.code);
    }
  }

  @override
  Future<void> signOut() => _firebaseAuth.signOut();
}
