import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_text_field.dart';
import '../../../shared/widgets/app_top_bar.dart';
import '../data/auth_error_messages.dart';
import '../data/auth_gateway.dart';
import '../data/form_validators.dart';
import '../providers/auth_providers.dart';
import 'login_screen.dart';

class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  ConsumerState<ForgotPasswordScreen> createState() =>
      _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();

  bool _submitting = false;
  String? _errorMessage;
  String? _successMessage;
  Timer? _cooldownTicker;

  @override
  void initState() {
    super.initState();
    _syncCooldownTicker();
  }

  @override
  void dispose() {
    _cooldownTicker?.cancel();
    _emailController.dispose();
    super.dispose();
  }

  int _remainingCooldownSeconds(DateTime? until) {
    if (until == null) return 0;
    final milliseconds = until.difference(DateTime.now()).inMilliseconds;
    if (milliseconds <= 0) return 0;
    // Bulat ke atas agar tepat setelah kirim tampil 60 (atau sesuai retryAfter),
    // bukan 59 karena `inSeconds` membuang pecahan detik.
    return (milliseconds + 999) ~/ 1000;
  }

  /// Timer lokal hanya untuk memperbarui angka hitung mundur di widget ini;
  /// batas waktu sebenarnya disimpan di `passwordResetCooldownProvider`
  /// (ProviderScope), bukan di widget yang bisa ter-dispose.
  void _syncCooldownTicker() {
    final remaining = _remainingCooldownSeconds(
      ref.read(passwordResetCooldownProvider),
    );
    if (remaining <= 0) {
      _cooldownTicker?.cancel();
      _cooldownTicker = null;
      return;
    }
    if (_cooldownTicker != null) return;
    _cooldownTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final left = _remainingCooldownSeconds(
        ref.read(passwordResetCooldownProvider),
      );
      if (left <= 0) {
        _cooldownTicker?.cancel();
        _cooldownTicker = null;
      }
      setState(() {});
    });
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _submitting = true;
      _errorMessage = null;
      _successMessage = null;
    });

    final submittedEmail = _emailController.text.trim();

    try {
      await ref
          .read(passwordResetApiProvider)
          .sendPasswordResetEmail(submittedEmail);
      if (!mounted) return;
      ref
          .read(passwordResetCooldownProvider.notifier)
          .setUntil(DateTime.now().add(const Duration(seconds: 60)));
      setState(
        () => _successMessage = passwordResetSuccessMessage(submittedEmail),
      );
      _syncCooldownTicker();
    } on BackendFailure catch (error) {
      if (!mounted) return;
      if (error.statusCode == 429 &&
          error.retryAfter != null &&
          error.retryAfter! > 0) {
        ref.read(passwordResetCooldownProvider.notifier).setUntil(
              DateTime.now().add(Duration(seconds: error.retryAfter!)),
            );
        _syncCooldownTicker();
      }
      setState(() => _errorMessage = mapAuthError(error));
    } catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = mapAuthError(error));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final remainingSeconds = _remainingCooldownSeconds(
      ref.watch(passwordResetCooldownProvider),
    );
    final cooldownActive = !_submitting && remainingSeconds > 0;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            AppTopBar(
              title: 'Lupa sandi',
              showBack: true,
              onBack: () {
                if (context.canPop()) {
                  context.pop();
                } else {
                  context.go('/login');
                }
              },
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: AppCard(
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: AppDecorations.card(
                            color: AppColors.goldLight,
                          ),
                          child: const Text(
                            'Masukkan email akunmu. Kami kirim tautan untuk membuat kata sandi baru.',
                            style: TextStyle(color: AppColors.border),
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (_errorMessage != null) ...[
                          ErrorBanner(message: _errorMessage!),
                          const SizedBox(height: 12),
                        ],
                        if (_successMessage != null) ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: AppDecorations.card(
                              color: AppColors.goldLight,
                            ),
                            child: Text(
                              _successMessage!,
                              style: const TextStyle(
                                color: AppColors.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        AppTextField(
                          controller: _emailController,
                          label: 'Email',
                          labelAbove: true,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.done,
                          validator: validateEmail,
                        ),
                        const SizedBox(height: 12),
                        AppButton(
                          label: cooldownActive
                              ? 'Kirim ulang ($remainingSeconds)'
                              : 'Kirim tautan',
                          isLoading: _submitting,
                          onPressed:
                              _submitting || cooldownActive ? null : _submit,
                        ),
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed:
                              _submitting ? null : () => context.go('/login'),
                          child: const Text('Kembali ke Masuk'),
                        ),
                      ],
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
