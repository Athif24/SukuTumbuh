import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../shared/widgets/app_card.dart';
import '../../auth/screens/login_screen.dart';
import '../../transactions/providers/transactions_providers.dart';
import '../../transactions/utils/transaction_error_messages.dart';
import '../../transactions/widgets/transaction_tile.dart';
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
      if (mounted) {
        ref.read(profileControllerProvider.notifier).load();
        ref.read(transactionSummaryControllerProvider.notifier).load();
        ref.read(recentTransactionsControllerProvider.notifier).load();
      }
    });
  }

  Future<void> _refresh() async {
    await Future.wait([
      ref.read(profileControllerProvider.notifier).refresh(),
      ref.read(transactionSummaryControllerProvider.notifier).refresh(),
      ref.read(recentTransactionsControllerProvider.notifier).refresh(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final profileState = ref.watch(profileControllerProvider);
    final summaryState = ref.watch(transactionSummaryControllerProvider);
    final recentState = ref.watch(recentTransactionsControllerProvider);

    final summaryError = summaryState.hasError
        ? mapTransactionError(summaryState.error!)
        : null;
    final recentError = recentState.hasError
        ? mapTransactionError(recentState.error!)
        : null;
    final profileError = profileState.hasError
        ? mapTransactionError(profileState.error!)
        : null;
    final errorMessage = summaryError ?? recentError ?? profileError;

    return SafeArea(
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            Row(
              children: [
                Image.asset(
                  'assets/images/logo-sukutumbuh.png',
                  height: 40,
                  width: 40,
                  errorBuilder: (context, error, stackTrace) => const Icon(
                    Icons.eco,
                    size: 36,
                    color: AppColors.primary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'SukuTumbuh',
                    style: Theme.of(context).textTheme.titleLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  onPressed: () => context.go('/profile'),
                  icon: const Icon(Icons.person_outline),
                  tooltip: 'Profil',
                  color: AppColors.border,
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (errorMessage != null) ...[
              ErrorBanner(message: errorMessage),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _refresh,
                child: const Text('Coba Lagi'),
              ),
              const SizedBox(height: 12),
            ],
            if (summaryState.isLoading) ...[
              AppCard(
                child: Column(
                  children: [
                    const Center(child: CircularProgressIndicator()),
                    const SizedBox(height: 8),
                    Text(
                      'Memuat saldo...',
                      style: const TextStyle(color: AppColors.border),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ] else ...[
              _SummaryCard(
                label: 'Saldo tersedia',
                amount: summaryState.value?.balance ?? 0,
                color: AppColors.primary,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _SummaryCard(
                      label: 'Pemasukan',
                      amount: summaryState.value?.totalIncome ?? 0,
                      color: AppColors.primary,
                      compact: true,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _SummaryCard(
                      label: 'Pengeluaran',
                      amount: summaryState.value?.totalExpense ?? 0,
                      color: AppColors.error,
                      compact: true,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Catatan terbaru',
                    style: Theme.of(context).textTheme.headlineLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  onPressed: () => StatefulNavigationShell.of(context).goBranch(1),
                  child: const Text('Lihat semua'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (recentState.isLoading) ...[
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              ),
            ] else if (recentState.hasError) ...[
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ErrorBanner(message: mapTransactionError(recentState.error!)),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: _refresh,
                      child: const Text('Coba Lagi'),
                    ),
                  ],
                ),
              ),
            ] else if (recentState.value == null ||
                recentState.value!.isEmpty) ...[
              AppCard(
                child: Column(
                  children: [
                    const Icon(Icons.receipt_long_outlined,
                        size: 40, color: AppColors.border),
                    const SizedBox(height: 8),
                    const Text(
                      'Belum ada catatan',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Mulai catat pemasukan atau pengeluaran pertamamu.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: () =>
                          StatefulNavigationShell.of(context).goBranch(2),
                      child: const Text('Catat sekarang'),
                    ),
                  ],
                ),
              ),
            ] else ...[
              AppCard(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                child: Column(
                  children: [
                    for (int i = 0; i < recentState.value!.length; i++) ...[
                      if (i > 0) const Divider(height: 1),
                      TransactionTile(transaction: recentState.value![i]),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.label,
    required this.amount,
    required this.color,
    this.compact = false,
  });

  final String label;
  final int amount;
  final Color color;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final amountText = formatRupiah(amount);
    final estimatedChars = amountText.length;
    final fontSize = compact
        ? (estimatedChars > 14
            ? 10.0
            : estimatedChars > 11
                ? 12.0
                : 14.0)
        : (estimatedChars > 16
            ? 12.0
            : estimatedChars > 13
                ? 14.0
                : 16.0);

    return AppCard(
      padding: EdgeInsets.all(compact ? 12 : 16),
      color: color,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              label,
              maxLines: 1,
              style: const TextStyle(
                color: Colors.white,
                fontFamily: 'PressStart2P',
                fontSize: 10,
                height: 1.6,
              ),
            ),
          ),
          const SizedBox(height: 12),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              amountText,
              maxLines: 1,
              style: TextStyle(
                color: Colors.white,
                fontFamily: 'PressStart2P',
                fontSize: fontSize,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
