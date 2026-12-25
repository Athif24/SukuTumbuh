String formatRupiah(num amount) {
  final bool isNegative = amount < 0;
  final String digits = amount.round().abs().toString();
  final StringBuffer buffer = StringBuffer();

  for (int i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) {
      buffer.write('.');
    }
    buffer.write(digits[i]);
  }

  return '${isNegative ? '-' : ''}Rp$buffer';
}
