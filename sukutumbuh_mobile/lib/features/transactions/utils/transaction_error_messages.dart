import '../../auth/data/auth_error_messages.dart';
import '../../auth/data/auth_gateway.dart';
import '../providers/transactions_providers.dart';

const String kOfflineServerMutationMessage =
    'Ubah/hapus catatan yang sudah tersimpan di server '
    'membutuhkan koneksi internet';

String mapTransactionError(Object error) {
  if (error is QueueBusyFailure) {
    return 'Catatan sedang dikirim, coba sebentar lagi';
  }
  if (error is OfflineMutationFailure) {
    return kOfflineServerMutationMessage;
  }
  if (error is BackendFailure) {
    if (error.statusCode == 404) {
      return 'Transaksi tidak ditemukan. Muat ulang daftar.';
    }
    if (error.statusCode == 400) {
      return 'Data transaksi tidak valid. Periksa kembali isian Anda.';
    }
    if (error.statusCode == 409) {
      return 'ID transaksi sudah dipakai akun lain. '
          'Perbaiki catatan atau hapus lalu catat ulang.';
    }
  }
  return mapAuthError(error);
}
