import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/offline/offline_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_text_field.dart';
import '../../../shared/widgets/app_top_bar.dart';
import '../../../shared/widgets/hard_shadow.dart';
import '../../../shared/widgets/skeleton_shimmer.dart';
import '../../../shared/widgets/top_loading_bar.dart';
import '../../reminders/models/reminder_settings.dart';
import '../../reminders/providers/reminder_providers.dart';
import '../../auth/data/auth_error_messages.dart';
import '../../auth/data/form_validators.dart';
import '../../auth/providers/auth_providers.dart';
import '../../auth/screens/login_screen.dart';
import '../../home/providers/profile_provider.dart';
import '../../transactions/providers/offline_sync_controller.dart';
import '../../update/providers/update_providers.dart';
import '../../update/widgets/update_dialog.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  final _deletePasswordController = TextEditingController();

  bool _signingOut = false;
  bool _deleting = false;
  bool _logoutDialogOpen = false;
  String? _successMessage;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(profileControllerProvider.notifier).load();
      ref.read(reminderControllerProvider.notifier).loadForCurrentUser();
    });
  }

  @override
  void dispose() {
    _deletePasswordController.dispose();
    super.dispose();
  }

  Future<void> _showEditNameDialog(String currentName) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _EditNameDialog(currentName: currentName),
    );

    if (saved == true && mounted) {
      setState(() {
        _successMessage = 'Nama berhasil diperbarui';
        _errorMessage = null;
      });
    }
  }

  Future<void> _openChangePassword() async {
    final changed = await context.push<bool>('/profile/password');
    if (changed == true && mounted) {
      setState(() => _errorMessage = null);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Kata sandi diubah')),
      );
    }
  }

  Future<void> _checkForUpdate() async {
    final outcome = await ref.read(updateControllerProvider.notifier).checkManual();
    if (!mounted) return;
    switch (outcome) {
      case ManualCheckOutcome.updateAvailable:
        final release = ref.read(updateControllerProvider).release;
        await showUpdateDialog(
          context,
          force: release?.isForce ?? false,
        );
        return;
      case ManualCheckOutcome.upToDate:
        _showUpdateMessage('Aplikasi sudah versi terbaru');
        return;
      case ManualCheckOutcome.notFound:
        _showUpdateMessage('Belum ada rilis');
        return;
      case ManualCheckOutcome.rateLimited:
        _showUpdateMessage('Terlalu banyak permintaan, coba lagi nanti');
        return;
      case ManualCheckOutcome.failed:
        _showUpdateMessage('Gagal memeriksa pembaruan. Periksa internet.');
        return;
    }
  }

  void _showUpdateMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _confirmSignOut() async {
    if (_logoutDialogOpen || _signingOut || _deleting) return;
    setState(() {
      _logoutDialogOpen = true;
      _errorMessage = null;
    });

    var pendingCount = 0;
    try {
      final uid = ref.read(authGatewayProvider).currentUser?.uid;
      if (uid != null) {
        pendingCount = await ref.read(offlineStoreProvider).pendingCount(uid);
      }
    } catch (_) {
      pendingCount = 0;
    }

    if (!mounted) {
      _logoutDialogOpen = false;
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Keluar?'),
        content: Text(
          pendingCount > 0
              ? 'Ada $pendingCount catatan belum terkirim. Catatan tetap tersimpan di HP ini dan dikirim saat kamu masuk lagi.'
              : 'Kamu yakin ingin keluar dari akun ini?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          HardShadow(
            child: FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Keluar'),
            ),
          ),
        ],
      ),
    );

    if (!mounted) {
      _logoutDialogOpen = false;
      return;
    }

    setState(() => _logoutDialogOpen = false);
    if (confirmed == true) {
      await _signOut();
    }
  }

  Future<void> _signOut() async {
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
                  setDialogState(() => dialogError = 'Sandi wajib diisi');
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
    final offlineStatus = ref.watch(offlineStatusProvider);
    final profileFirstLoad =
        ref.read(profileControllerProvider.notifier).isFirstLoadPending &&
            !profileState.hasError &&
            !offlineStatus.isOffline;
    final profile = profileState.value;
    final currentUser = ref.watch(authStateChangesProvider).value;
    final email = profile?.email ?? currentUser?.email;
    final reminderState = ref.watch(reminderControllerProvider);

    final displayName = (profile?.name ?? '').trim();
    final nameLabel = displayName.isEmpty ? 'Nama belum diisi' : displayName;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: TopLoadingBar(
        active: profileState.isLoading,
        child: SafeArea(
        child: Column(
          children: [
            const AppTopBar(title: 'Profil'),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (profileState.hasError && profile == null) ...[
                    ErrorBanner(message: mapAuthError(profileState.error!)),
                    const SizedBox(height: 12),
                    HardShadow(
                      child: OutlinedButton(
                        onPressed: () => ref
                            .read(profileControllerProvider.notifier)
                            .load(force: true),
                        child: const Text('Coba Lagi'),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                children: [
                  if (profileFirstLoad)
                    const _ProfileSkeletonCard()
                  else if (profileState.hasError && profile == null)
                    const SizedBox.shrink()
                  else
                    AppCard(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final stacked = constraints.maxWidth < 260 ||
                              MediaQuery.textScalerOf(context).scale(1) > 1.15;
                          final action = HardShadow(
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 48),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                              ),
                              onPressed: () => _showEditNameDialog(displayName),
                              child: const Text('Ubah nama'),
                            ),
                          );
                          final identity = Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                nameLabel,
                                style: const TextStyle(
                                  color: AppColors.border,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 16,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                email ?? '-',
                                style: const TextStyle(color: AppColors.border),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          );
                          if (stacked) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                identity,
                                const SizedBox(height: 12),
                                action,
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(child: identity),
                              const SizedBox(width: 12),
                              action,
                            ],
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 16),
                  _DailyReminderSection(
                    isSkeleton: profileFirstLoad,
                    state: reminderState,
                    onToggleExpense: (enabled) => ref
                        .read(reminderControllerProvider.notifier)
                        .setExpenseEnabled(enabled),
                    onToggleIncome: (enabled) => ref
                        .read(reminderControllerProvider.notifier)
                        .setIncomeEnabled(enabled),
                    onPickExpenseTime: (time) => ref
                        .read(reminderControllerProvider.notifier)
                        .setExpenseTime(time),
                    onPickIncomeTime: (time) => ref
                        .read(reminderControllerProvider.notifier)
                        .setIncomeTime(time),
                    onRequestPermission: () => ref
                        .read(reminderControllerProvider.notifier)
                        .requestPermissionFromUser(),
                  ),
                  const SizedBox(height: 12),
                  _AppUpdateSection(
                    isSkeleton: profileFirstLoad,
                    onCheck: _checkForUpdate,
                  ),
                  const SizedBox(height: 12),
                  if (_successMessage != null) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: AppDecorations.card(color: AppColors.goldLight),
                      child: Text(
                        _successMessage!,
                        style: const TextStyle(color: AppColors.primary),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (_errorMessage != null) ...[
                    ErrorBanner(message: _errorMessage!),
                    const SizedBox(height: 12),
                  ],
                  AppButton(
                    label: 'Ubah kata sandi',
                    onPressed: (email == null || email.isEmpty || _signingOut || _deleting)
                        ? null
                        : _openChangePassword,
                  ),
                  const SizedBox(height: 12),
                  AppButton(
                    label: 'Keluar',
                    isLoading: _signingOut,
                    backgroundColor: AppColors.border,
                    foregroundColor: AppColors.surface,
                    onPressed: _signingOut || _deleting || _logoutDialogOpen
                        ? null
                        : _confirmSignOut,
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.center,
                    child: TextButton(
                      onPressed: email == null || _deleting || _signingOut
                          ? null
                          : () => _confirmDelete(email),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.primary,
                      ),
                      child: _deleting
                          ? const SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Hapus akun'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }
}

class _ProfileSkeletonCard extends StatelessWidget {
  const _ProfileSkeletonCard();

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      builder: (context, progress) => AppCard(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final identity = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SkeletonShimmer.bar(progress, height: 16, width: 140),
                const SizedBox(height: 8),
                SkeletonShimmer.bar(progress, height: 12, width: 110),
              ],
            );
            final action =
                SkeletonShimmer.bar(progress, height: 48, width: 100);
            if (constraints.maxWidth < 260 ||
                MediaQuery.textScalerOf(context).scale(1) > 1.15) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  identity,
                  const SizedBox(height: 12),
                  action,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: identity),
                const SizedBox(width: 12),
                action,
              ],
            );
          },
        ),
      ),
    );
  }
}

class _AppUpdateSection extends ConsumerWidget {
  const _AppUpdateSection({
    required this.onCheck,
    this.isSkeleton = false,
  });

  final VoidCallback onCheck;
  final bool isSkeleton;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final versionAsync = ref.watch(installedAppVersionProvider);
    final updateState = ref.watch(updateControllerProvider);
    final versionLabel = versionAsync.maybeWhen(
      data: (info) => 'Versi ${info.version}',
      orElse: () => 'Versi -',
    );
    final checking = updateState.status == UpdateStatus.checking;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Aplikasi',
          style: TextStyle(
            fontFamily: AppFonts.title,
            fontSize: 12,
            color: AppColors.border,
          ),
        ),
        const SizedBox(height: 8),
        if (isSkeleton)
          SkeletonShimmer(
            builder: (context, progress) => AppCard(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: SkeletonShimmer.bar(progress, height: 14, width: 90),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 160,
                    child: SkeletonShimmer.bar(progress, height: 40),
                  ),
                ],
              ),
            ),
          )
        else
          AppCard(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  versionLabel,
                  style: const TextStyle(
                    color: AppColors.border,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 160,
                child: AppButton(
                  label: 'Cek Pembaruan',
                  isLoading: checking,
                  onPressed: checking ? null : onCheck,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DailyReminderSection extends StatelessWidget {
  const _DailyReminderSection({
    this.isSkeleton = false,
    required this.state,
    required this.onToggleExpense,
    required this.onToggleIncome,
    required this.onPickExpenseTime,
    required this.onPickIncomeTime,
    required this.onRequestPermission,
  });

  final bool isSkeleton;
  final ReminderUiState state;
  final ValueChanged<bool> onToggleExpense;
  final ValueChanged<bool> onToggleIncome;
  final ValueChanged<TimeOfDay> onPickExpenseTime;
  final ValueChanged<TimeOfDay> onPickIncomeTime;
  final VoidCallback onRequestPermission;

  Future<void> _pickTime(
    BuildContext context,
    TimeOfDay initial,
    ValueChanged<TimeOfDay> onPicked,
  ) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
      builder: (context, child) {
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
          child: child!,
        );
      },
    );
    if (picked != null) onPicked(picked);
  }

  @override
  Widget build(BuildContext context) {
    final granted = state.permissionGranted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Pengingat harian',
          style: TextStyle(
            fontFamily: AppFonts.title,
            fontSize: 12,
            color: AppColors.border,
          ),
        ),
        const SizedBox(height: 8),
        if (isSkeleton)
          SkeletonShimmer(
            builder: (context, progress) => AppCard(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SkeletonShimmer.bar(progress, height: 14, width: 180),
                  const SizedBox(height: 8),
                  SkeletonShimmer.bar(progress, height: 13, width: 30),
                  const SizedBox(height: 6),
                  SkeletonShimmer.bar(progress, height: 36),
                  const SizedBox(height: 12),
                  SkeletonShimmer.bar(progress, height: 14, width: 160),
                  const SizedBox(height: 8),
                  SkeletonShimmer.bar(progress, height: 13, width: 30),
                  const SizedBox(height: 6),
                  SkeletonShimmer.bar(progress, height: 36),
                ],
              ),
            ),
          )
        else
        AppCard(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ReminderToggleRow(
                label: 'Ingatkan catat pengeluaran',
                checked: granted && state.settings.expenseEnabled,
                onChanged: onToggleExpense,
              ),
              const SizedBox(height: 8),
              const Text(
                'Jam',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: AppColors.border,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 6),
              _ReminderTimeBox(
                time: formatReminderTime(
                  state.settings.expenseHour,
                  state.settings.expenseMinute,
                ),
                onTap: () => _pickTime(
                  context,
                  state.settings.expenseTime,
                  onPickExpenseTime,
                ),
              ),
              const SizedBox(height: 8),
              _ReminderToggleRow(
                label: 'Ingatkan catat pemasukan',
                checked: granted && state.settings.incomeEnabled,
                onChanged: onToggleIncome,
              ),
              const SizedBox(height: 8),
              const Text(
                'Jam',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: AppColors.border,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 6),
              _ReminderTimeBox(
                time: formatReminderTime(
                  state.settings.incomeHour,
                  state.settings.incomeMinute,
                ),
                onTap: () => _pickTime(
                  context,
                  state.settings.incomeTime,
                  onPickIncomeTime,
                ),
              ),
              if (!granted) ...[
                const SizedBox(height: 8),
                const Text(
                  'Notifikasi belum diizinkan',
                  style: TextStyle(
                    color: AppColors.border,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                AppButton(
                  label: 'Izinkan',
                  onPressed: onRequestPermission,
                ),
                if (state.devicePrompted) ...[
                  const SizedBox(height: 8),
                  const Text(
                    'Pengaturan HP > Aplikasi > SukuTumbuh > Notifikasi',
                    style: TextStyle(color: AppColors.border, fontSize: 12),
                  ),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ReminderToggleRow extends StatelessWidget {
  const _ReminderToggleRow({
    required this.label,
    required this.checked,
    required this.onChanged,
  });

  final String label;
  final bool checked;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: InkWell(
        onTap: () => onChanged(!checked),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontFamily: AppFonts.body,
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                  color: AppColors.border,
                ),
              ),
            ),
            Checkbox(
              value: checked,
              onChanged: (value) => onChanged(value ?? false),
              fillColor: WidgetStateProperty.resolveWith((states) {
                if (checked) return AppColors.primary;
                return AppColors.surface;
              }),
              checkColor: AppColors.surface,
              side: const BorderSide(
                color: AppColors.border,
                width: AppDecorations.borderWidth,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReminderTimeBox extends StatelessWidget {
  const _ReminderTimeBox({
    required this.time,
    required this.onTap,
  });

  final String time;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      width: double.infinity,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppDecorations.radius),
            border: Border.all(
              color: AppColors.border,
              width: AppDecorations.borderWidth,
            ),
            boxShadow: const [
              BoxShadow(
                color: AppColors.border,
                offset: AppDecorations.shadowOffset,
                blurRadius: 0,
              ),
            ],
          ),
          alignment: Alignment.centerLeft,
          child: Text(
            time,
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              color: AppColors.border,
            ),
          ),
        ),
      ),
    );
  }
}

class _EditNameDialog extends ConsumerStatefulWidget {
  const _EditNameDialog({required this.currentName});

  final String currentName;

  @override
  ConsumerState<_EditNameDialog> createState() => _EditNameDialogState();
}

class _EditNameDialogState extends ConsumerState<_EditNameDialog> {
  late final TextEditingController _controller;
  final _formKey = GlobalKey<FormState>();
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.currentName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(profileControllerProvider.notifier)
          .updateName(_controller.text.trim());
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = mapAuthError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Ubah nama'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null) ...[
              ErrorBanner(message: _error!),
              const SizedBox(height: 12),
            ],
            AppTextField(
              controller: _controller,
              label: 'Nama',
              labelAbove: true,
              validator: validateName,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Batal'),
        ),
        AppButton(
          label: 'Simpan',
          isLoading: _saving,
          onPressed: _saving ? null : _submit,
        ),
      ],
    );
  }
}
