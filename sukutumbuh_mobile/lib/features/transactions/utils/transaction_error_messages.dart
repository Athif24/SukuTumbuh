import '../../auth/data/auth_error_messages.dart';
import '../../auth/data/auth_gateway.dart';

String mapTransactionError(Object error) {
  if (error is BackendFailure) {
    if (error.statusCode == 404) {
      return 'Transaksi tidak ditemukan. Muat ulang daftar.';
    }
    if (error.statusCode == 400) {
      return 'Data transaksi tidak valid. Periksa kembali isian Anda.';
    }
  }
  return mapAuthError(error);
}
