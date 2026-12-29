import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_text_field.dart';
import '../../../shared/widgets/app_top_bar.dart';
import '../../auth/data/auth_error_messages.dart';
import '../../auth/data/form_validators.dart';
import '../../auth/providers/auth_providers.dart';
import '../../auth/screens/login_screen.dart';

class ChangePasswordScreen extends ConsumerStatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  ConsumerState<ChangePasswordScreen> createState() =>
      _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends ConsumerState<ChangePasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _currentPasswordController = TextEditingController();
  final _newPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  bool _submitting = false;
  String? _errorMessage;

  @override
  void dispose() {
    _currentPasswordController.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  String? _validateCurrentPassword(String? value) {
    if (value == null || value.isEmpty) return 'Kata sandi lama wajib diisi';
    return null;
  }

  String? _validateNewPassword(String? value) {
    final error = validatePassword(value);
    if (error != null) {
      return error.replaceFirst('Sandi', 'Kata sandi baru');
    }
    if (value == _currentPasswordController.text) {
      return 'Kata sandi baru tidak boleh sama dengan kata sandi lama';
    }
    return null;
  }

  String? _validateConfirmPassword(String? value) {
    if (value == null || value.isEmpty) {
      return 'Ulangi kata sandi baru wajib diisi';
    }
    if (value != _newPasswordController.text) {
      return 'Ulangi kata sandi baru tidak sama';
    }
    return null;
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    final email = ref.read(authGatewayProvider).currentUser?.email;
    if (email == null || email.isEmpty) {
      setState(() {
        _errorMessage =
            'Sesi Anda tidak valid. Silakan masuk kembali lalu coba lagi';
      });
      return;
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    try {
      await ref.read(authRepositoryProvider).changePassword(
            currentPassword: _currentPasswordController.text,
            newPassword: _newPasswordController.text,
          );
      if (!mounted) return;
      context.pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = mapChangePasswordError(error));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _handleBack() {
    if (_submitting) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/profile');
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Column(
            children: [
              AppTopBar(
                title: 'Ubah kata sandi',
                showBack: true,
                backEnabled: !_submitting,
                onBack: _handleBack,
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
                          if (_errorMessage != null) ...[
                            ErrorBanner(message: _errorMessage!),
                            const SizedBox(height: 12),
                          ],
                          AppTextField(
                            controller: _currentPasswordController,
                            label: 'Kata sandi lama',
                            labelAbove: true,
                            obscureText: true,
                            textInputAction: TextInputAction.next,
                            enabled: !_submitting,
                            validator: _validateCurrentPassword,
                          ),
                          const SizedBox(height: 12),
                          AppTextField(
                            controller: _newPasswordController,
                            label: 'Kata sandi baru',
                            labelAbove: true,
                            obscureText: true,
                            textInputAction: TextInputAction.next,
                            enabled: !_submitting,
                            validator: _validateNewPassword,
                          ),
                          const SizedBox(height: 12),
                          AppTextField(
                            controller: _confirmPasswordController,
                            label: 'Ulangi kata sandi baru',
                            labelAbove: true,
                            obscureText: true,
                            textInputAction: TextInputAction.done,
                            enabled: !_submitting,
                            validator: _validateConfirmPassword,
                          ),
                          const SizedBox(height: 12),
                          AppButton(
                            label: 'Simpan',
                            isLoading: _submitting,
                            onPressed: _submitting ? null : _submit,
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
      ),
    );
  }
}
