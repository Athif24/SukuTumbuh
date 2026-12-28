import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/offline/offline_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_text_field.dart';
import '../../../shared/widgets/app_top_bar.dart';
import '../../../shared/widgets/hard_shadow.dart';
import '../../auth/screens/login_screen.dart';
import '../../transactions/models/queued_transaction.dart';
import '../../transactions/utils/rupiah_input_formatter.dart';
import '../providers/savings_providers.dart';
import '../utils/savings_format.dart';

const String _kOfflineEditMessage = 'Ubah target memerlukan koneksi internet.';

class SavingsTargetFormScreen extends ConsumerStatefulWidget {
  const SavingsTargetFormScreen({super.key, this.initialTarget});

  final SavingsTargetView? initialTarget;

  bool get isEdit => initialTarget != null;

  bool get canEdit {
    if (!isEdit) return true;
    final target = initialTarget!;
    if (!target.isQueuedTarget) return true;
    return target.queueStatus != QueueStatus.sending &&
        target.queueStatus != QueueStatus.failed &&
        target.queueStatus != QueueStatus.pendingDelete;
  }

  @override
  ConsumerState<SavingsTargetFormScreen> createState() =>
      _SavingsTargetFormScreenState();
}

class _SavingsTargetFormScreenState
    extends ConsumerState<SavingsTargetFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _amountController = TextEditingController();
  bool _submitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialTarget;
    if (initial != null) {
      _nameController.text = initial.name;
      _amountController.text = _formatInitialAmount(initial.targetAmount);
    }
  }

  String _formatInitialAmount(int amount) {
    final digits = amount.toString();
    final buffer = StringBuffer();
    for (int i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buffer.write('.');
      buffer.write(digits[i]);
    }
    return buffer.toString();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  String? _validateAmount(String? raw) {
    final amount = parseSavingsAmount(raw ?? '');
    if (amount == null) {
      return 'Nominal target wajib diisi dan maksimal Rp1.000.000.000.000';
    }
    return null;
  }

  Future<void> _submit() async {
    if (_submitting || (widget.isEdit && !widget.canEdit)) return;
    if (!_formKey.currentState!.validate()) return;
    final name = _nameController.text.trim();
    final amount = parseSavingsAmount(_amountController.text);
    if (amount == null) return;

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });
    try {
      final controller = ref.read(savingsQueueControllerProvider.notifier);
      final initial = widget.initialTarget;
      if (initial != null && !initial.isQueuedTarget) {
        // Target server: PATCH langsung (tidak diantrekan), wajib online.
        if (!await ref.read(connectivityGatewayProvider).isConnected()) {
          if (!mounted) return;
          setState(() => _errorMessage = _kOfflineEditMessage);
          return;
        }
        await controller.updateTarget(
          initial.id,
          name: name,
          targetAmount: amount,
        );
      } else if (initial != null) {
        await controller.updateQueuedTarget(
          initial.id,
          name: name,
          targetAmount: amount,
        );
      } else {
        await controller.createTarget(name: name, targetAmount: amount);
      }
      if (!mounted) return;
      context.pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = savingsErrorMessage(error));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.canEdit;
    final title = widget.isEdit ? 'Ubah Target' : 'Buat Target Baru';
    final serverTargetOffline =
        widget.isEdit &&
        !widget.initialTarget!.isQueuedTarget &&
        ref.watch(offlineStatusProvider).isOffline;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            AppTopBar(
              title: title,
              showBack: true,
              onBack: () => context.pop(false),
            ),
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Form(
                      key: _formKey,
                      child: AppCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              title,
                              style: Theme.of(context).textTheme.headlineLarge,
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 16),
                            if (serverTargetOffline &&
                                _errorMessage == null) ...[
                              const ErrorBanner(message: _kOfflineEditMessage),
                              const SizedBox(height: 16),
                            ],
                            if (widget.isEdit && !enabled) ...[
                              const ErrorBanner(
                                message:
                                    'Target yang sedang dikirim atau Gagal '
                                    'tidak dapat diubah.',
                              ),
                              const SizedBox(height: 16),
                            ],
                            if (_errorMessage != null) ...[
                              ErrorBanner(message: _errorMessage!),
                              const SizedBox(height: 16),
                            ],
                            AppTextField(
                              controller: _nameController,
                              label: 'Nama target',
                              hint: 'Contoh: Liburan',
                              enabled: enabled,
                              prefixIcon: Icons.flag_outlined,
                              maxLength: 50,
                              validator: validateSavingsTargetName,
                            ),
                            const SizedBox(height: 16),
                            AppTextField(
                              controller: _amountController,
                              label: 'Nominal target (Rp)',
                              hint: 'Contoh: 1.000.000',
                              enabled: enabled,
                              keyboardType: TextInputType.number,
                              prefixIcon: Icons.payments_outlined,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                RupiahInputFormatter(),
                              ],
                              validator: _validateAmount,
                            ),
                            const SizedBox(height: 24),
                            if (enabled)
                              AppButton(
                                label: widget.isEdit
                                    ? 'Simpan perubahan'
                                    : 'Buat target',
                                isLoading: _submitting,
                                onPressed: _submitting ? null : _submit,
                              ),
                            const SizedBox(height: 12),
                            HardShadow(
                              child: OutlinedButton(
                                onPressed: _submitting
                                    ? null
                                    : () => context.pop(false),
                                child: const Text('Batal'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
