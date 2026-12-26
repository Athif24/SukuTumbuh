import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/offline/offline_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_text_field.dart';
import '../../auth/data/auth_error_messages.dart';
import '../../auth/data/form_validators.dart';
import '../../auth/providers/auth_providers.dart';
import '../../auth/screens/login_screen.dart';
import '../../home/models/profile.dart';
import '../../home/providers/profile_provider.dart';
import '../../transactions/providers/offline_sync_controller.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _deletePasswordController = TextEditingController();

  String? _loadedUid;
  bool _savingName = false;
  bool _signingOut = false;
  bool _deleting = false;
  String? _successMessage;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(profileControllerProvider.notifier).load();
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _deletePasswordController.dispose();
    super.dispose();
  }

  Future<void> _saveName() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _savingName = true;
      _successMessage = null;
      _errorMessage = null;
    });

    try {
      await ref
          .read(profileControllerProvider.notifier)
          .updateName(_nameController.text.trim());
      if (!mounted) return;
      setState(() => _successMessage = 'Nama berhasil diperbarui');
    } catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = mapAuthError(error));
    } finally {
      if (mounted) setState(() => _savingName = false);
    }
  }

  Future<void> _signOut() async {
    final uid = ref.read(authGatewayProvider).currentUser?.uid;
    final pending =
        uid == null ? 0 : await ref.read(offlineStoreProvider).pendingCount(uid);
    if (!mounted) return;
    if (pending > 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Antrean belum terkirim'),
          content: Text(
            'Antrean belum terkirim ($pending catatan). Keluar? '
            'Antrean tetap tersimpan di HP ini dan akan dikirim saat masuk kembali.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Keluar'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() {
      _signingOut = true;
      _errorMessage = null;
    });

    try {
      ref.read(offlineSyncControllerProvider.notifier).cancelForCurrentUser();
      await ref.read(authRepositoryProvider).signOut();
    } catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = mapAuthError(error));
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  Future<void> _confirmDelete(String email) async {
    _deletePasswordController.clear();
    String? dialogError;
    final uid = ref.read(authGatewayProvider).currentUser?.uid;
    final pending =
        uid == null ? 0 : await ref.read(offlineStoreProvider).pendingCount(uid);
    if (!mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Hapus Akun?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Masukkan sandi untuk mengonfirmasi penghapusan akun '
                'dan seluruh profil Anda. Tindakan ini tidak dapat dibatalkan.',
              ),
              if (pending > 0) ...[
                const SizedBox(height: 12),
                Text(
                  'Antrean belum terkirim ($pending catatan, termasuk tabungan) '
                  'di HP ini juga akan dihapus.',
                ),
              ],
              const SizedBox(height: 16),
              if (dialogError != null) ...[
                ErrorBanner(message: dialogError!),
                const SizedBox(height: 12),
              ],
              AppTextField(
                controller: _deletePasswordController,
                label: 'Sandi',
                obscureText: true,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Batal'),
            ),
            AppButton(
              label: 'Hapus Akun',
              backgroundColor: AppColors.error,
              onPressed: () {
                if (_deletePasswordController.text.isEmpty) {
                  setDialogState(
                    () => dialogError = 'Sandi wajib diisi',
                  );
                  return;
                }
                Navigator.of(dialogContext).pop(true);
              },
            ),
          ],
        ),
      ),
    );

    final password = _deletePasswordController.text;

    if (confirmed != true || !mounted) return;

    setState(() {
      _deleting = true;
      _successMessage = null;
      _errorMessage = null;
    });

    try {
      await ref.read(profileControllerProvider.notifier).deleteAccount(
            email: email,
            password: password,
          );
    } catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = mapAuthError(error));
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profileState = ref.watch(profileControllerProvider);
    final profile = profileState.value;
    final currentUser = ref.watch(authStateChangesProvider).value;
    final email = profile?.email ?? currentUser?.email;

    ref.listen<AsyncValue<Profile?>>(
      profileControllerProvider,
      (previous, next) {
        final loaded = next.value;
        if (loaded != null && loaded.firebaseUid != _loadedUid) {
          _loadedUid = loaded.firebaseUid;
          _nameController.text = loaded.name ?? '';
        }
      },
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Profil')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Profil Saya',
                        style: Theme.of(context).textTheme.displayMedium,
                      ),
                      const SizedBox(height: 16),
                      if (profileState.isLoading)
                        const Center(child: CircularProgressIndicator())
                      else if (profileState.hasError) ...[
                        ErrorBanner(message: mapAuthError(profileState.error!)),
                        const SizedBox(height: 12),
                        OutlinedButton(
                          onPressed: () => ref
                              .read(profileControllerProvider.notifier)
                              .load(force: true),
                          child: const Text('Coba Lagi'),
                        ),
                      ] else ...[
                        Text(
                          'Email: ${email ?? '-'}',
                          style: const TextStyle(color: AppColors.border),
                        ),
                        const SizedBox(height: 20),
                        Form(
                          key: _formKey,
                          child: AppTextField(
                            controller: _nameController,
                            label: 'Nama',
                            prefixIcon: Icons.person_outline,
                            validator: validateName,
                          ),
                        ),
                        const SizedBox(height: 16),
                        AppButton(
                          label: 'Simpan Nama',
                          isLoading: _savingName,
                          onPressed: _savingName ? null : _saveName,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                if (_successMessage != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: AppDecorations.card(color: AppColors.goldLight),
                    child: Text(
                      _successMessage!,
                      style: const TextStyle(color: AppColors.primary),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                if (_errorMessage != null) ...[
                  ErrorBanner(message: _errorMessage!),
                  const SizedBox(height: 16),
                ],
                AppButton(
                  label: 'Keluar',
                  isLoading: _signingOut,
                  onPressed: _signingOut || _deleting ? null : _signOut,
                ),
                const SizedBox(height: 12),
                AppButton(
                  label: 'Hapus Akun',
                  isLoading: _deleting,
                  backgroundColor: AppColors.error,
                  onPressed: email == null || _deleting || _signingOut
                      ? null
                      : () => _confirmDelete(email),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
