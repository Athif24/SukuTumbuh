import '../../../core/utils/date_formatter.dart';

const int maxTransactionAmount = 1000000000000; // 1 triliun
const int maxDescriptionLength = 100;

String? validateTransactionAmount(String? value) {
  final raw = (value ?? '').replaceAll('.', '').replaceAll(' ', '').trim();
  if (raw.isEmpty) return 'Nominal wajib diisi';
  final parsed = int.tryParse(raw);
  if (parsed == null) return 'Nominal harus berupa angka';
  if (parsed <= 0) return 'Nominal harus lebih dari 0';
  if (parsed > maxTransactionAmount) {
    return 'Nominal maksimal Rp1.000.000.000.000';
  }
  return null;
}

String? validateTransactionDescription(String? value) {
  final text = (value ?? '').trim();
  if (text.isEmpty) return 'Keterangan wajib diisi';
  if (text.length > maxDescriptionLength) {
    return 'Keterangan maksimal $maxDescriptionLength karakter';
  }
  return null;
}

String? validateTransactionDate(String? value) {
  final text = (value ?? '').trim();
  if (text.isEmpty) return 'Tanggal wajib diisi';
  final parsed = DateFormatter.parseYmd(text);
  if (parsed == null) return 'Format tanggal tidak valid';
  // match backend range 1900-01-01 .. 2100-12-31
  if (text.compareTo('1900-01-01') < 0 || text.compareTo('2100-12-31') > 0) {
    return 'Tanggal di luar rentang yang diizinkan';
  }
  return null;
}

int parseAmountDigits(String value) {
  final raw = value.replaceAll('.', '').replaceAll(' ', '').trim();
  return int.tryParse(raw) ?? 0;
}
