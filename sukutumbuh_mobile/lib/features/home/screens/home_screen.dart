import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../auth/data/auth_error_messages.dart';
import '../../auth/providers/register_controller.dart';
import '../../auth/screens/login_screen.dart';
import '../providers/profile_provider.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(profileControllerProvider.notifier).load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final profileState = ref.watch(profileControllerProvider);
    final registerState = ref.watch(registerControllerProvider);
    final profile = profileState.value;
    final registerError =
        registerState.hasError ? mapAuthError(registerState.error!) : null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Beranda'),
        actions: [
          IconButton(
            onPressed: () => context.go('/profile'),
            icon: const Icon(Icons.person_outline),
            tooltip: 'Profil',
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.asset(
                  'assets/images/logo-sukutumbuh.png',
                  height: 100,
                  errorBuilder: (context, error, stackTrace) => const Icon(
                    Icons.eco,
                    size: 72,
                    color: AppColors.primary,
                  ),
                ),
                const SizedBox(height: 24),
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (profileState.isLoading) ...[
                        const Center(
                          child: CircularProgressIndicator(),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Memuat profil...',
                          textAlign: TextAlign.center,
                        ),
                      ] else if (profileState.hasError) ...[
                        ErrorBanner(
                          message: mapAuthError(profileState.error!),
                        ),
                        const SizedBox(height: 16),
                        AppButton(
                          label: 'Coba Lagi',
                          onPressed: () =>
                              ref.read(profileControllerProvider.notifier).load(
                                    force: true,
                                  ),
                        ),
                      ] else ...[
                        Text(
                          'Halo, ${profile?.greetingName ?? 'Pengguna'}!',
                          style: Theme.of(context).textTheme.displayMedium,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        if (profile?.email != null)
                          Text(
                            profile!.email!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: AppColors.border),
                          ),
                      ],
                      if (registerError != null) ...[
                        const SizedBox(height: 16),
                        ErrorBanner(message: registerError),
                      ],
                      const SizedBox(height: 24),
                      AppButton(
                        label: 'Lihat Profil',
                        onPressed: () => context.go('/profile'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
