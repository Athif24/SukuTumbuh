import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/offline/offline_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_text_field.dart';
import '../../../shared/widgets/app_top_bar.dart';
import '../../../shared/widgets/hard_shadow.dart';
import '../../auth/providers/auth_providers.dart';
import '../../auth/screens/login_screen.dart';
import '../models/transaction.dart';
import '../providers/transactions_providers.dart';
import '../utils/rupiah_input_formatter.dart';
import '../utils/transaction_error_messages.dart';
import '../utils/transaction_validators.dart';

class TransactionFormScreen extends ConsumerStatefulWidget {
  const TransactionFormScreen({super.key, this.initialTransaction});

  final TransactionItem? initialTransaction;

  bool get isEdit => initialTransaction != null;

  @override
  ConsumerState<TransactionFormScreen> createState() =>
      _TransactionFormScreenState();
}

class _TransactionFormScreenState extends ConsumerState<TransactionFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _descriptionController = TextEditingController();

  late TransactionType _type;
  late DateTime _selectedDate;
  bool _submitting = false;
  String? _errorMessage;
  String? _lastUid;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialTransaction;
    _type = initial?.type ?? TransactionType.expense;
    _selectedDate =
        DateFormatter.parseYmd(initial?.date ?? DateFormatter.todayYmd()) ??
            DateFormatter.todayLocal();
    if (initial != null) {
      _amountController.text = _formatInitialAmount(initial.amount);
      _descriptionController.text = initial.description;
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
    _amountController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  void _resetForm() {
    _formKey.currentState?.reset();
    _amountController.clear();
    _descriptionController.clear();
    setState(() {
      _type = TransactionType.expense;
      _selectedDate = DateFormatter.todayLocal();
      _errorMessage = null;
    });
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

    final amount = parseAmountDigits(_amountController.text);
    final description = _descriptionController.text.trim();
    final date = DateFormatter.toYmd(_selectedDate);

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    try {
      final mutation = ref.read(transactionMutationControllerProvider.notifier);
      if (widget.isEdit) {
        final isQueued = ref.read(offlineQueueLookupProvider).containsKey(
              widget.initialTransaction!.id,
            );
        if (!isQueued &&
            (!await ref.read(connectivityGatewayProvider).isConnected() ||
                ref.read(offlineStatusProvider).isOffline)) {
          if (!mounted) return;
          setState(() => _errorMessage = kOfflineServerMutationMessage);
          return;
        }
        await mutation.update(
          id: widget.initialTransaction!.id,
          type: _type,
          amount: amount,
          description: description,
          date: date,
          previousDate: widget.initialTransaction!.date,
        );
      } else {
        await mutation.create(
          type: _type,
          amount: amount,
          description: description,
          date: date,
        );
      }
      if (!mounted) return;
      if (widget.isEdit) {
        context.pop(true);
      } else {
        _resetForm();
        // kembali ke Beranda
        StatefulNavigationShell.of(context).goBranch(0);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = mapTransactionError(error));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Reset form saat ganti akun (hanya untuk mode Catat, bukan edit).
    final uid = ref.watch(authStateChangesProvider).value?.uid;
    if (!widget.isEdit && uid != _lastUid) {
      _lastUid = uid;
      // reset setelah frame agar aman saat build
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.isEdit) _resetForm();
      });
    }

    final isIncome = _type == TransactionType.income;
    final activeColor = isIncome ? AppColors.primary : AppColors.error;
    final title = widget.isEdit ? 'Ubah Catatan' : 'Catat Transaksi';
    final queue = ref.watch(offlineQueueLookupProvider);
    final serverTransactionOffline = widget.isEdit &&
        !queue.containsKey(widget.initialTransaction!.id) &&
        ref.watch(offlineStatusProvider).isOffline;
    final submitLabel =
        isIncome ? 'Simpan pemasukan' : 'Simpan pengeluaran';

    final content = Align(
        alignment: Alignment.topCenter,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (serverTransactionOffline &&
                            _errorMessage == null) ...[
                          const ErrorBanner(
                            message: kOfflineServerMutationMessage,
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (_errorMessage != null) ...[
                          ErrorBanner(message: _errorMessage!),
                          const SizedBox(height: 16),
                        ],
                        _TypeToggle(
                          value: _type,
                          onChanged: _submitting
                              ? null
                              : (value) => setState(() => _type = value),
                        ),
                        const SizedBox(height: 16),
                        AppTextField(
                          controller: _amountController,
                          label: 'Nominal (Rp)',
                          hint: 'Contoh: 50.000',
                          keyboardType: TextInputType.number,
                          textInputAction: TextInputAction.next,
                          prefixIcon: Icons.payments_outlined,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            RupiahInputFormatter(),
                          ],
                          validator: validateTransactionAmount,
                        ),
                        const SizedBox(height: 16),
                        AppTextField(
                          controller: _descriptionController,
                          label: 'Keterangan',
                          hint: 'Contoh: Makan siang',
                          textInputAction: TextInputAction.next,
                          prefixIcon: Icons.notes_outlined,
                          maxLength: maxDescriptionLength,
                          validator: validateTransactionDescription,
                        ),
                        const SizedBox(height: 8),
                        InkWell(
                          onTap: _submitting ? null : _pickDate,
                          borderRadius: BorderRadius.circular(AppDecorations.radius),
                          child: InputDecorator(
                            decoration: const InputDecoration(
                              labelText: 'Tanggal',
                              prefixIcon: Icon(Icons.calendar_today_outlined,
                                  color: AppColors.border),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    DateFormatter.displayIdFromYmd(
                                      DateFormatter.toYmd(_selectedDate),
                                    ),
                                    style: const TextStyle(color: AppColors.border),
                                  ),
                                ),
                                const Icon(Icons.edit_calendar_outlined,
                                    size: 18, color: AppColors.border),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        AppButton(
                          label: submitLabel,
                          isLoading: _submitting,
                          backgroundColor: activeColor,
                          onPressed: _submitting ? null : _submit,
                        ),
                        if (widget.isEdit) ...[
                          const SizedBox(height: 12),
                          HardShadow(
                            child: OutlinedButton(
                              onPressed:
                                  _submitting ? null : () => context.pop(false),
                              child: const Text('Batal'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            AppTopBar(
              title: title,
              showBack: widget.isEdit,
              onBack: widget.isEdit ? () => context.pop(false) : null,
            ),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }
}

class _TypeToggle extends StatelessWidget {
  const _TypeToggle({required this.value, required this.onChanged});

  final TransactionType value;
  final ValueChanged<TransactionType>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _ToggleChip(
            label: 'Pengeluaran',
            selected: value == TransactionType.expense,
            selectedColor: AppColors.error,
            onTap: onChanged == null
                ? null
                : () => onChanged!(TransactionType.expense),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _ToggleChip(
            label: 'Pemasukan',
            selected: value == TransactionType.income,
            selectedColor: AppColors.primary,
            onTap: onChanged == null
                ? null
                : () => onChanged!(TransactionType.income),
          ),
        ),
      ],
    );
  }
}

class _ToggleChip extends StatelessWidget {
  const _ToggleChip({
    required this.label,
    required this.selected,
    required this.selectedColor,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color selectedColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : AppColors.border;
    return HardShadow(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppDecorations.radius),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          decoration: BoxDecoration(
            color: selected ? selectedColor : AppColors.surface,
            borderRadius: BorderRadius.circular(AppDecorations.radius),
            border: Border.all(color: AppColors.border, width: 2),
            boxShadow: selected
                ? const [
                    BoxShadow(
                      color: AppColors.border,
                      offset: Offset(2, 2),
                      blurRadius: 0,
                    )
                  ]
                : null,
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: fg,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
        ),
      ),
    );
  }
}
