import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/core/utils/currency_formatter.dart';
import 'package:sukutumbuh_mobile/core/utils/date_formatter.dart';
import 'package:sukutumbuh_mobile/features/transactions/utils/rupiah_input_formatter.dart';
import 'package:sukutumbuh_mobile/features/transactions/utils/transaction_validators.dart';

TextEditingValue _format(String input) {
  final formatter = RupiahInputFormatter();
  return formatter.formatEditUpdate(
    TextEditingValue.empty,
    TextEditingValue(text: input),
  );
}

void main() {
  group('formatRupiah', () {
    test('format positif dengan pemisah ribuan', () {
      expect(formatRupiah(0), 'Rp0');
      expect(formatRupiah(50000), 'Rp50.000');
      expect(formatRupiah(1000000000000), 'Rp1.000.000.000.000');
    });

    test('saldo negatif tampil benar dengan tanda minus', () {
      expect(formatRupiah(-1), '-Rp1');
      expect(formatRupiah(-150000), '-Rp150.000');
      expect(formatRupiah(-1000000000000), '-Rp1.000.000.000.000');
    });
  });

  group('DateFormatter', () {
    test('toYmd memakai komponen lokal tanpa konversi UTC', () {
      final local = DateTime(2026, 12, 24, 23, 30);
      expect(DateFormatter.toYmd(local), '2026-12-24');
      expect(DateFormatter.displayIdFromYmd('2026-12-24'), '24 Des 2026');
    });

    test('parseYmd menolak tanggal kalender tidak valid', () {
      expect(DateFormatter.parseYmd('2026-02-29'), isNull);
      expect(DateFormatter.parseYmd('2026-12-24')?.day, 24);
    });
  });

  group('RupiahInputFormatter', () {
    test('menambah pemisah titik dan membuang non-digit', () {
      expect(_format('1234567').text, '1.234.567');
      expect(_format('1.000.000.000.000').text, '1.000.000.000.000');
      expect(_format('abc12x3').text, '123');
    });
  });

  group('Validasi transaksi (cermin backend)', () {
    test('nominal wajib, positif, integer, maks 1 triliun', () {
      expect(validateTransactionAmount(''), 'Nominal wajib diisi');
      expect(validateTransactionAmount('0'), 'Nominal harus lebih dari 0');
      expect(validateTransactionAmount('1,5'), 'Nominal harus berupa angka');
      expect(validateTransactionAmount('1.000.000.000.000'), isNull);
      expect(
        validateTransactionAmount('1.000.000.000.001'),
        'Nominal maksimal Rp1.000.000.000.000',
      );
      expect(parseAmountDigits('1.234.567'), 1234567);
    });

    test('keterangan trim 1-100 karakter', () {
      expect(validateTransactionDescription('   '), 'Keterangan wajib diisi');
      expect(validateTransactionDescription('a' * 100), isNull);
      expect(
        validateTransactionDescription('a' * 101),
        'Keterangan maksimal 100 karakter',
      );
    });

    test('tanggal kalender valid dan range 1900-2100', () {
      expect(validateTransactionDate('2026-02-29'), 'Format tanggal tidak valid');
      expect(validateTransactionDate('1899-12-31'),
          'Tanggal di luar rentang yang diizinkan');
      expect(validateTransactionDate('2101-01-01'),
          'Tanggal di luar rentang yang diizinkan');
      expect(validateTransactionDate('2026-12-24'), isNull);
    });
  });
}
