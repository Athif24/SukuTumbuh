import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_text_field.dart';
import '../../../shared/widgets/app_top_bar.dart';
import '../data/auth_error_messages.dart';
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

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _submitting = true;
      _errorMessage = null;
      _successMessage = null;
    });

    try {
      await ref.read(authRepositoryProvider).sendPasswordResetEmail(
            _emailController.text.trim(),
          );
      if (!mounted) return;
      setState(() => _successMessage = neutralPasswordResetMessage);
    } catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = mapAuthError(error));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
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
                          label: 'Kirim tautan',
                          isLoading: _submitting,
                          onPressed: _submitting ? null : _submit,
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
