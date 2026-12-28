import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_text_field.dart';
import '../../../shared/widgets/app_top_bar.dart';
import '../../../shared/widgets/hard_shadow.dart';
import '../../auth/screens/login_screen.dart';
import '../../transactions/providers/transactions_providers.dart';
import '../../transactions/utils/rupiah_input_formatter.dart';
import '../models/savings_entry.dart';
import '../providers/savings_providers.dart';
import '../utils/savings_format.dart';

class SavingsEntryFormArgs {
  const SavingsEntryFormArgs({required this.target, required this.type});

  final SavingsTargetView target;
  final SavingsEntryType type;
}

class SavingsEntryFormScreen extends ConsumerStatefulWidget {
  const SavingsEntryFormScreen({super.key, required this.args});

  final SavingsEntryFormArgs args;

  @override
  ConsumerState<SavingsEntryFormScreen> createState() =>
      _SavingsEntryFormScreenState();
}

class _SavingsEntryFormScreenState
    extends ConsumerState<SavingsEntryFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();
  DateTime _selectedDate = DateFormatter.todayLocal();
  bool _submitting = false;
  String? _errorMessage;

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  String? _validateAmount(String? raw) {
    final amount = parseSavingsAmount(raw ?? '');
    if (amount == null) {
      return 'Nominal wajib diisi dan maksimal Rp1.000.000.000.000';
    }
    if (widget.args.type == SavingsEntryType.withdraw &&
        amount > widget.args.target.savedAmount) {
      return 'Melebihi tabungan terkumpul';
    }
    return null;
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(1900, 1, 1),
      lastDate: DateTime(2100, 12, 31),
      locale: const Locale('id'),
      helpText: 'Pilih tanggal',
      cancelText: 'Batal',
      confirmText: 'Pilih',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _selectedDate = DateTime(picked.year, picked.month, picked.day);
    });
  }

  Future<void> _submit() async {
    if (_submitting) return;
    if (!_formKey.currentState!.validate()) return;
    final amount = parseSavingsAmount(_amountController.text);
    if (amount == null) return;

    final isDeposit = widget.args.type == SavingsEntryType.deposit;
    if (isDeposit) {
      final balance =
          ref.read(transactionSummaryControllerProvider).value?.balance ?? 0;
      if (amount > balance) {
        final proceed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Saldo tersedia kurang'),
            content: const Text(
              'Setoran melebihi saldo tersedia, saldo akan menjadi negatif. '
              'Lanjutkan?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Lanjutkan'),
              ),
            ],
          ),
        );
        if (proceed != true || !mounted) return;
      }
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });
    try {
      await ref
          .read(savingsQueueControllerProvider.notifier)
          .createEntry(
            targetId: widget.args.target.id,
            type: widget.args.type,
            amount: amount,
            note: _noteController.text.trim(),
            date: DateFormatter.toYmd(_selectedDate),
          );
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
    final isDeposit = widget.args.type == SavingsEntryType.deposit;
    final activeColor = isDeposit ? AppColors.primary : AppColors.gold;
    final title = isDeposit ? 'Setor Tabungan' : 'Tarik Tabungan';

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
                            const SizedBox(height: 6),
                            Text(
                              widget.args.target.name,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                color: AppColors.border,
                              ),
                            ),
                            if (!isDeposit) ...[
                              const SizedBox(height: 6),
                              Text(
                                'Terkumpul: ${formatRupiah(widget.args.target.savedAmount)}',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: AppColors.border,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                            const SizedBox(height: 16),
                            if (_errorMessage != null) ...[
                              ErrorBanner(message: _errorMessage!),
                              const SizedBox(height: 16),
                            ],
                            AppTextField(
                              controller: _amountController,
                              label: 'Nominal (Rp)',
                              hint: 'Contoh: 50.000',
                              keyboardType: TextInputType.number,
                              prefixIcon: Icons.payments_outlined,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                RupiahInputFormatter(),
                              ],
                              validator: _validateAmount,
                            ),
                            const SizedBox(height: 16),
                            AppTextField(
                              controller: _noteController,
                              label: 'Keterangan (opsional)',
                              hint: 'Contoh: Gajian',
                              prefixIcon: Icons.notes_outlined,
                              maxLength: 100,
                              validator: validateSavingsNote,
                            ),
                            const SizedBox(height: 8),
                            InkWell(
                              onTap: _submitting ? null : _pickDate,
                              borderRadius: BorderRadius.circular(
                                AppDecorations.radius,
                              ),
                              child: InputDecorator(
                                decoration: const InputDecoration(
                                  labelText: 'Tanggal',
                                  prefixIcon: Icon(
                                    Icons.calendar_today_outlined,
                                    color: AppColors.border,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        DateFormatter.displayIdFromYmd(
                                          DateFormatter.toYmd(_selectedDate),
                                        ),
                                        style: const TextStyle(
                                          color: AppColors.border,
                                        ),
                                      ),
                                    ),
                                    const Icon(
                                      Icons.edit_calendar_outlined,
                                      size: 18,
                                      color: AppColors.border,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 24),
                            AppButton(
                              label: isDeposit
                                  ? 'Simpan setoran'
                                  : 'Simpan penarikan',
                              isLoading: _submitting,
                              backgroundColor: activeColor,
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
