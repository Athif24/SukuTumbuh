import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/offline/offline_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../shared/widgets/animated_value.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_top_bar.dart';
import '../../../shared/widgets/hard_shadow.dart';
import '../../../shared/widgets/skeleton_shimmer.dart';
import '../../../shared/widgets/top_loading_bar.dart';
import '../../auth/screens/login_screen.dart';
import '../../transactions/models/queued_transaction.dart';
import '../../transactions/providers/offline_sync_controller.dart';
import '../../transactions/providers/transactions_providers.dart';
import '../providers/savings_providers.dart';
import '../utils/savings_format.dart';
import '../widgets/savings_target_card.dart';

class SavingsScreen extends ConsumerStatefulWidget {
  const SavingsScreen({super.key});

  @override
  ConsumerState<SavingsScreen> createState() => _SavingsScreenState();
}

class _SavingsScreenState extends ConsumerState<SavingsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(savingsViewControllerProvider.notifier).load();
        ref.read(transactionSummaryControllerProvider.notifier).load();
      }
    });
  }

  Future<void> _refresh() async {
    await ref.read(offlineSyncControllerProvider.notifier).sync(forceRefresh: true);
    await ref.read(savingsViewControllerProvider.notifier).load(force: true);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(savingsViewControllerProvider);
    final summaryState = ref.watch(transactionSummaryControllerProvider);
    final offlineStatus = ref.watch(offlineStatusProvider);
    // Total tabungan dan kartu target berganti ke data bersamaan pada pemuatan
    // pertama; bagian yang error/offline langsung memakai tampilan lama.
    final settledOffline = offlineStatus.isOffline;
    final targetsFailed = state.error != null && state.targets.isEmpty;
    final summaryPending =
        ref.read(transactionSummaryControllerProvider.notifier).isFirstLoadPending &&
            !summaryState.hasError &&
            !settledOffline;
    final targetsPending =
        ref.read(savingsViewControllerProvider.notifier).isFirstLoadPending &&
            !targetsFailed &&
            !settledOffline;
    final pageFirstLoad = summaryPending || targetsPending;
    final totalSkeleton =
        pageFirstLoad && !summaryState.hasError && !settledOffline;
    final targetsSkeleton = pageFirstLoad && !targetsFailed && !settledOffline;
    final notice = ref.watch(savingsSyncNoticeProvider);
    final totalSavings = summaryState.value?.totalSavings ?? 0;
    final failedCount = state.targets
            .where((e) => e.queueStatus == QueueStatus.failed)
            .length +
        state.entriesByTarget.values.fold(
          0,
          (sum, entries) =>
              sum +
              entries.items
                  .where((e) => e.queueItem?.status == QueueStatus.failed)
                  .length,
        );

    return TopLoadingBar(
      active: state.isLoading || summaryState.isLoading,
      child: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppTopBar(title: 'Menabung'),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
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
                if (notice != null) ...[
                  ErrorBanner(message: notice),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () =>
                          ref.read(savingsSyncNoticeProvider.notifier).clear(),
                      child: const Text('Tutup pesan'),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                if (failedCount > 0) ...[
                  AppCard(
                    color: AppColors.goldLight,
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      '$failedCount antrean tabungan gagal dan tidak dihitung ke '
                      'total. Buka detail target untuk menghapus lalu mencatat ulang.',
                      style: const TextStyle(
                        color: AppColors.border,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (state.error != null && state.targets.isEmpty) ...[
                  ErrorBanner(message: savingsErrorMessage(state.error)),
                  const SizedBox(height: 12),
                  HardShadow(
                    child: OutlinedButton(
                      onPressed: _refresh,
                      child: const Text('Coba Lagi'),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: _TotalSavingsCard(
              key: const Key('total-savings-card'),
              totalSavings: totalSavings,
              isLoading: totalSkeleton,
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                children: [
                  if (targetsSkeleton) ...[
                    SkeletonShimmer.targetCards(count: 2),
                  ] else if (state.targets.isEmpty) ...[
                    AppCard(
                      child: Column(
                        children: [
                          const Icon(Icons.savings_outlined,
                              size: 44, color: AppColors.border),
                          const SizedBox(height: 8),
                          const Text(
                            'Belum ada target',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Buat target pertama dan mulai menabung.',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    for (final target in state.targets) ...[
                      SavingsTargetCard(
                        target: target,
                        onTap: () => context.push(
                          '/savings/targets/detail',
                          extra: target.id,
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: AppButton(
              label: 'Buat target baru',
              icon: Icons.add,
              backgroundColor: AppColors.gold,
              foregroundColor: AppColors.border,
              onPressed: () => context.push('/savings/targets/new'),
            ),
          ),
        ],
      ),
      ),
    );
  }
}

class _TotalSavingsCard extends StatelessWidget {
  const _TotalSavingsCard({
    super.key,
    required this.totalSavings,
    this.isLoading = false,
  });

  final int totalSavings;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return SkeletonShimmer(
        builder: (context, progress) => AppCard(
          color: AppColors.goldLight,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SkeletonShimmer.goldBar(progress, height: 10, width: 100),
              const SizedBox(height: 12),
              SkeletonShimmer.goldBar(progress, height: 16, width: 130),
            ],
          ),
        ),
      );
    }
    final length = formatRupiah(totalSavings).length;
    final fontSize = length > 16 ? 12.0 : length > 13 ? 14.0 : 16.0;
    return AppCard(
      color: AppColors.goldLight,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              'Total tabungan',
              style: TextStyle(
                color: AppColors.border,
                fontFamily: AppFonts.title,
                fontSize: 10,
                height: 1.6,
              ),
            ),
          ),
          const SizedBox(height: 12),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: AnimatedRupiah(
              motionKey: 'nabung:total',
              branch: 4,
              value: totalSavings,
              style: TextStyle(
                color: AppColors.border,
                fontFamily: AppFonts.title,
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
