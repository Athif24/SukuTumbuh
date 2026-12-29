import '../../../core/offline/offline_store.dart';
import '../../home/data/profile_api.dart';
import '../../home/models/profile.dart';
import 'auth_error_messages.dart';
import 'auth_gateway.dart';

class AuthRepository {
  AuthRepository(this._auth, this._profileApi, this._offlineStore);

  final AuthGateway _auth;
  final ProfileApi _profileApi;
  final OfflineStore _offlineStore;

  Future<void> signIn({
    required String email,
    required String password,
  }) =>
      _auth.signIn(email: email, password: password);

  /// Urutan wajib pendaftaran; berjalan di repository (ProviderScope),
  /// bukan di widget yang dapat ter-dispose saat router redirect.
  Future<void> register({
    required String name,
    required String email,
    required String password,
  }) async {
    final user = await _auth.register(email: email, password: password);
    await user.updateDisplayName(name);
    await user.getIdToken(true);
    await _profileApi.getMe();
    await _profileApi.patchName(name);
  }

  Future<void> sendPasswordResetEmail(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email);
    } on AuthFailure catch (e) {
      // Pesan netral: jangan membocorkan apakah email terdaftar.
      if (e.code == 'user-not-found') return;
      rethrow;
    }
  }

  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final user = _auth.currentUser;
    final email = user?.email;
    if (user == null || email == null || email.isEmpty) {
      throw const AuthFailure('requires-recent-login');
    }

    await _auth.reauthenticate(email: email, password: currentPassword);
    await user.updatePassword(newPassword);
    try {
      await user.getIdToken(true);
    } catch (_) {
      // updatePassword sudah berhasil; kegagalan refresh token diabaikan.
    }
  }

  Future<Profile> updateName(String name) async {
    final profile = await _profileApi.patchName(name);
    final user = _auth.currentUser;
    if (user != null) {
      await user.updateDisplayName(name);
      await user.getIdToken(true);
    }
    return profile;
  }

  /// Urutan wajib hapus akun: reautentikasi -> DELETE /me ->
  /// hapus akun Firebase. Tidak ada GET /me pada jalur ini.
  Future<void> deleteAccount({
    required String email,
    required String password,
  }) async {
    await _auth.reauthenticate(email: email, password: password);
    await _profileApi.deleteMe();

    final user = _auth.currentUser;
    if (user == null) {
      throw AccountDeleteFailure(accountDeleteFailureMessage(null));
    }

    try {
      await user.delete();
    } on AuthFailure catch (e) {
      throw AccountDeleteFailure(accountDeleteFailureMessage(e.code));
    } catch (_) {
      throw const AccountDeleteFailure(
        'Profil di server sudah dihapus, tetapi akun Firebase gagal dihapus. '
        'Silakan masuk kembali lalu coba hapus akun lagi dari layar Profil',
      );
    }

    // Hapus cache & antrean milik akun ini hanya setelah akun benar-benar terhapus.
    await _offlineStore.clearAccount(user.uid);
  }

  Future<void> signOut() => _auth.signOut();
}
