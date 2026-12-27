import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/offline/offline_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../shared/widgets/app_card.dart';
import '../../reminders/providers/reminder_providers.dart';
import '../../auth/screens/login_screen.dart';
import '../../transactions/providers/offline_sync_controller.dart';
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
        unawaited(
          ref
              .read(reminderControllerProvider.notifier)
              .maybePromptPermissionOnFirstHomeEntry(),
        );
      }
    });
  }

  Future<void> _refresh() async {
    await ref.read(offlineSyncControllerProvider.notifier).sync();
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
    final offlineStatus = ref.watch(offlineStatusProvider);
    final queued = ref.watch(offlineQueueLookupProvider);
    final failedCount = failedQueueCount(queued.values.toList());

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
            if (offlineStatus.isOffline) ...[
              AppCard(
                color: AppColors.goldLight,
                padding: const EdgeInsets.all(12),
                child: const Text(
                  'Offline, data terakhir',
                  style: TextStyle(
                    color: AppColors.border,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (failedCount > 0) ...[
              AppCard(
                color: AppColors.goldLight,
                padding: const EdgeInsets.all(12),
                child: Text(
                  '$failedCount catatan gagal belum dihitung ke saldo. '
                  'Perbaiki atau hapus di Riwayat.',
                  style: const TextStyle(
                    color: AppColors.border,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (errorMessage != null) ...[
              ErrorBanner(message: errorMessage),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _refresh,
                child: const Text('Coba Lagi'),
              ),
              const SizedBox(height: 12),
            ],
            _SummaryCard(
              label: 'Saldo tersedia',
              amount: summaryState.value?.balance,
              backgroundColor: AppColors.primary,
              labelColor: Colors.white,
              amountColor: Colors.white,
            ),
            const SizedBox(height: 12),
            InkWell(
              onTap: () => StatefulNavigationShell.of(context).goBranch(4),
              borderRadius: BorderRadius.circular(AppDecorations.radius),
              child: _SummaryCard(
                label: 'Tabungan (terpisah)',
                amount: summaryState.value?.totalSavings,
                backgroundColor: AppColors.goldLight,
                labelColor: AppColors.border,
                amountColor: AppColors.primary,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _SummaryCard(
                    label: 'Pemasukan',
                    amount: summaryState.value?.totalIncome,
                    backgroundColor: AppColors.surface,
                    labelColor: AppColors.border,
                    amountColor: AppColors.primary,
                    compact: true,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _SummaryCard(
                    label: 'Pengeluaran',
                    amount: summaryState.value?.totalExpense,
                    backgroundColor: AppColors.surface,
                    labelColor: AppColors.border,
                    amountColor: AppColors.error,
                    compact: true,
                  ),
                ),
              ],
            ),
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
            ] else if (!recentState.hasError &&
                (recentState.value == null || recentState.value!.isEmpty)) ...[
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
            ] else if (!recentState.hasError) ...[
              AppCard(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                child: Column(
                  children: [
                    for (int i = 0; i < recentState.value!.length; i++) ...[
                      if (i > 0) const Divider(height: 1),
                      TransactionTile(
                        transaction: recentState.value![i],
                        queueStatus:
                            queued[recentState.value![i].id]?.status,
                        failureReason:
                            queued[recentState.value![i].id]?.failureReason,
                      ),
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
    required this.backgroundColor,
    required this.labelColor,
    required this.amountColor,
    this.compact = false,
  });

  final String label;
  final int? amount;
  final Color backgroundColor;
  final Color labelColor;
  final Color amountColor;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final amountText = amount == null ? '—' : formatRupiah(amount!);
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
      color: backgroundColor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              label,
              maxLines: 1,
              style: TextStyle(
                color: labelColor,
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
                color: amountColor,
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
