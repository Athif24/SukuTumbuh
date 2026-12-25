final RegExp _emailPattern = RegExp(r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,}$');

String? validateName(String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return 'Nama wajib diisi';
  if (text.length > 100) return 'Nama maksimal 100 karakter';
  return null;
}

String? validateEmail(String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return 'Email wajib diisi';
  if (!_emailPattern.hasMatch(text)) return 'Format email tidak valid';
  return null;
}

String? validatePassword(String? value) {
  final text = value ?? '';
  if (text.isEmpty) return 'Sandi wajib diisi';
  if (text.length < 6) return 'Sandi minimal 6 karakter';
  return null;
}

String? validateRequiredPassword(String? value) {
  if (value == null || value.isEmpty) return 'Sandi wajib diisi';
  return null;
}
