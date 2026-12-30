import 'auth_gateway.dart';

/// Ditentukan di aplikasi (tidak bergantung pada `message` dari server).
String passwordResetSuccessMessage(String email) =>
    'Jika $email terdaftar, tautan sudah dikirim. Cek Kotak Masuk dan folder Spam. Kalau ada di Spam, tandai "Bukan spam".';

String mapAuthError(Object error) {
  if (error is AccountDeleteFailure) return error.message;

  if (error is AuthFailure) {
    switch (error.code) {
      case 'invalid-credential':
      case 'wrong-password':
      case 'user-not-found':
        return 'Email atau sandi salah';
      case 'invalid-email':
        return 'Format email tidak valid';
      case 'email-already-in-use':
        return 'Email sudah terdaftar';
      case 'weak-password':
        return 'Sandi terlalu lemah (minimal 6 karakter)';
      case 'too-many-requests':
        return 'Terlalu banyak percobaan. Coba lagi nanti';
      case 'network-request-failed':
        return 'Koneksi internet gagal. Periksa jaringan Anda';
      case 'requires-recent-login':
        return 'Sesi Anda terlalu lama. Silakan masuk kembali lalu coba lagi';
      case 'user-disabled':
        return 'Akun ini telah dinonaktifkan';
      default:
        return 'Terjadi kesalahan. Silakan coba lagi';
    }
  }

  if (error is BackendFailure) {
    if (error.statusCode == 401) {
      return 'Sesi berakhir. Silakan masuk kembali';
    }
    if (error.statusCode == 400) {
      return 'Data yang dikirim tidak valid. Periksa kembali isian Anda';
    }
    if (error.statusCode == 404) {
      return 'Profil tidak ditemukan. Silakan masuk kembali';
    }
    if (error.statusCode == 429) {
      return 'Terlalu banyak permintaan. Tunggu sebentar lalu coba lagi';
    }
    return 'Gagal menghubungi server. Coba lagi nanti';
  }

  return 'Terjadi kesalahan. Silakan coba lagi';
}

String mapChangePasswordError(Object error) {
  if (error is AuthFailure) {
    switch (error.code) {
      case 'invalid-credential':
      case 'wrong-password':
        return 'Kata sandi lama salah';
      case 'weak-password':
        return 'Sandi terlalu lemah (minimal 6 karakter)';
      case 'too-many-requests':
        return 'Terlalu banyak percobaan. Coba lagi nanti';
      case 'network-request-failed':
        return 'Koneksi internet gagal. Periksa jaringan Anda';
      case 'requires-recent-login':
        return 'Sesi Anda terlalu lama. Silakan masuk kembali lalu coba lagi';
      default:
        return 'Terjadi kesalahan. Silakan coba lagi';
    }
  }

  return 'Terjadi kesalahan. Silakan coba lagi';
}

String accountDeleteFailureMessage(String? authErrorCode) {
  if (authErrorCode == 'requires-recent-login') {
    return 'Profil di server sudah dihapus, tetapi sesi Anda terlalu lama untuk '
        'menghapus akun Firebase. Silakan masuk kembali lalu hapus akun lagi '
        'dari layar Profil';
  }
  return 'Profil di server sudah dihapus, tetapi akun Firebase gagal dihapus. '
      'Silakan masuk kembali lalu coba hapus akun lagi dari layar Profil';
}
