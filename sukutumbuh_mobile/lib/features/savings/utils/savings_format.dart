import '../../auth/data/auth_gateway.dart';
import '../models/queued_savings.dart';

/// Setara `OfflineMutationFailure` pada transaksi: perubahan target/setoran
/// yang sudah tersimpan di server wajib online, tidak masuk antrean.
class OfflineSavingsMutationFailure implements Exception {
  const OfflineSavingsMutationFailure();
}

const String kOfflineSavingsMutationMessage =
    'Ubah/hapus target atau setoran yang sudah tersimpan di server '
    'membutuhkan koneksi internet';

const String kOfflineSavingsLoadMessage =
    'Tidak ada koneksi internet. Coba lagi saat online.';

String formatRupiah(int value) {
  final negative = value < 0;
  final digits = value.abs().toString();
  final formatted = digits.replaceAllMapped(
    RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
    (match) => '${match[1]}.',
  );
  return '${negative ? '-' : ''}Rp$formatted';
}

/// Persen tercapai (bisa > 100 bila setoran melebihi target).
int savingsPercent(int savedAmount, int targetAmount) {
  if (targetAmount <= 0) return 0;
  return ((savedAmount / targetAmount) * 100).round();
}

/// Proporsi 0..1 untuk progress bar.
double savingsProgress(int savedAmount, int targetAmount) {
  if (targetAmount <= 0 || savedAmount <= 0) return 0;
  return (savedAmount / targetAmount).clamp(0.0, 1.0);
}

int savingsRemaining(int savedAmount, int targetAmount) =>
    targetAmount - savedAmount;

String? validateSavingsTargetName(String? raw) {
  final name = (raw ?? '').trim();
  if (name.isEmpty) return 'Nama target wajib diisi';
  if (name.length > 50) return 'Nama target maksimal 50 karakter';
  return null;
}

int? parseSavingsAmount(String raw) {
  final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.isEmpty) return null;
  final value = int.tryParse(digits);
  if (value == null || value <= 0) return null;
  if (value > 1000000000000) return null;
  return value;
}

String? validateSavingsNote(String? raw) {
  final note = (raw ?? '').trim();
  if (note.length > 100) return 'Keterangan maksimal 100 karakter';
  return null;
}

String savingsErrorMessage(Object? error) {
  if (error is OfflineSavingsMutationFailure) {
    return kOfflineSavingsMutationMessage;
  }
  if (error is BackendFailure) {
    if (error.statusCode == null) {
      return kOfflineSavingsLoadMessage;
    }
    if (error.errorCode == 'INSUFFICIENT_SAVINGS') {
      return 'Tabungan target tidak cukup untuk penarikan ini.';
    }
    if (error.errorCode == 'ID_CONFLICT') {
      return 'ID sudah dipakai data lain. Hapus lalu catat ulang.';
    }
    switch (error.statusCode) {
      case 400:
        return error.errorMessage ?? 'Data tidak valid. Periksa kembali isian.';
      case 401:
        return 'Sesi berakhir. Silakan masuk lagi.';
      case 404:
        return 'Target atau entri sudah tidak ada di server.';
      case 409:
        return error.errorMessage ?? 'Perubahan bertentangan dengan data server.';
      default:
        return 'Gagal memuat data (${error.statusCode}). Coba lagi.';
    }
  }
  if (error is SavingsFailureCode) {
    switch (error) {
      case SavingsFailureCode.insufficientSavings:
        return 'Tabungan target tidak cukup untuk penarikan ini.';
      case SavingsFailureCode.idConflict:
        return 'ID sudah dipakai data lain. Hapus lalu catat ulang.';
      case SavingsFailureCode.targetDeleted:
        return 'Target sudah dihapus di server.';
      case SavingsFailureCode.badRequest:
        return 'Data tidak valid. Periksa kembali isian.';
      case SavingsFailureCode.other:
        return 'Gagal mengirim antrean tabungan.';
    }
  }
  return 'Terjadi kesalahan. Coba lagi.';
}
