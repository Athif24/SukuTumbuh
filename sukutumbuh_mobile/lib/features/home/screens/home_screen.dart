import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/offline/offline_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../shared/widgets/animated_value.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_top_bar.dart';
import '../../../shared/widgets/hard_shadow.dart';
import '../../../shared/widgets/skeleton_shimmer.dart';
import '../../../shared/widgets/top_loading_bar.dart';
import '../../reminders/providers/reminder_providers.dart';
import '../../auth/providers/auth_providers.dart';
import '../../auth/screens/login_screen.dart';
import '../../statistics/providers/statistics_providers.dart';
import '../../statistics/utils/statistics_calculator.dart';
import '../../transactions/providers/offline_sync_controller.dart';
import '../../transactions/providers/transactions_providers.dart';
import '../../transactions/utils/transaction_error_messages.dart';
import '../../transactions/widgets/transaction_tile.dart';
import '../../update/providers/update_providers.dart';
import '../../update/widgets/update_dialog.dart';
import '../providers/profile_provider.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  HomeAveragesState? _lastAverages;
  final _refreshIndicatorKey = GlobalKey<RefreshIndicatorState>();
  final _fixedKey = GlobalKey();
  final _recentScrollController = ScrollController();
  double? _fixedHeight;
  double _fixedDragAccum = 0;

  @override
  void dispose() {
    _recentScrollController.dispose();
    super.dispose();
  }

  void _measureFixedHeight() {
    if (!mounted) return;
    final renderObject = _fixedKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) return;
    final height = renderObject.size.height;
    if (_fixedHeight == null || (_fixedHeight! - height).abs() > 1) {
      setState(() => _fixedHeight = height);
    }
  }

  /// Saat provider dihitung ulang, pertahankan nilai terakhir untuk uid yang
  /// sama agar kartu tidak berkedip; ganti akun langsung mengosongkan nilai lama.
  HomeAveragesState? _resolveAverages(WidgetRef ref) {
    final authUser = ref.watch(authStateChangesProvider).asData?.value;
    final uid = authUser?.uid ?? ref.read(authGatewayProvider).currentUser?.uid;
    final averagesAsync = ref.watch(homeAveragesProvider);
    final data = averagesAsync.asData?.value;
    if (data != null) {
      _lastAverages = data;
      return data;
    }
    if (uid != null && _lastAverages?.uid == uid) return _lastAverages;
    _lastAverages = null;
    return null;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(profileControllerProvider.notifier).load();
        ref.read(transactionSummaryControllerProvider.notifier).load();
        ref.read(recentTransactionsControllerProvider.notifier).load();
        unawaited(_refreshAverages());
        unawaited(_autoCheckForUpdate());
        unawaited(
          ref
              .read(reminderControllerProvider.notifier)
              .maybePromptPermissionOnFirstHomeEntry(),
        );
      }
    });
  }

  Future<void> _autoCheckForUpdate() async {
    final foundUpdate = await ref
        .read(updateControllerProvider.notifier)
        .checkForUpdateIfNeeded();
    if (!mounted || !foundUpdate) return;
    final updateState = ref.read(updateControllerProvider);
    if (updateState.status == UpdateStatus.available) {
      await showUpdateDialog(
        context,
        force: updateState.release?.isForce ?? false,
      );
    }
  }

  Future<void> _refreshAverages() async {
    if (ref.read(offlineStatusProvider).isOffline) return;
    await ref.read(statisticsControllerProvider.notifier).refreshAfterSync();
  }

  Future<void> _refresh() async {
    await ref.read(offlineSyncControllerProvider.notifier).sync();
    await Future.wait([
      ref.read(profileControllerProvider.notifier).refresh(),
      ref.read(transactionSummaryControllerProvider.notifier).refresh(),
      ref.read(recentTransactionsControllerProvider.notifier).refresh(),
      _refreshAverages(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureFixedHeight());
    final profileState = ref.watch(profileControllerProvider);
    final summaryState = ref.watch(transactionSummaryControllerProvider);
    final recentState = ref.watch(recentTransactionsControllerProvider);
    final averagesAsync = ref.watch(homeAveragesProvider);
    final averages = _resolveAverages(ref);
    final offlineStatus = ref.watch(offlineStatusProvider);

    // Skeleton halaman Beranda menyala bersamaan saat pemuatan pertama,
    // lalu seluruh kartu berganti ke data bersamaan. Bagian yang error/offline
    // langsung memakai tampilan lama dan tidak menahan bagian lain.
    final settledOffline = offlineStatus.isOffline;
    final summaryPending =
        ref.read(transactionSummaryControllerProvider.notifier).isFirstLoadPending &&
            !summaryState.hasError &&
            !settledOffline;
    final recentPending =
        ref.read(recentTransactionsControllerProvider.notifier).isFirstLoadPending &&
            !recentState.hasError &&
            !settledOffline;
    // Hitung ulang homeAveragesProvider (mis. setelah setoran) bukan pemuatan
    // pertama, sehingga kartu rata-rata tidak boleh berkedip jadi skeleton.
    final pageFirstLoad = summaryPending || recentPending;
    final summarySkeleton =
        pageFirstLoad && !summaryState.hasError && !settledOffline;
    final recentSkeleton =
        pageFirstLoad && !recentState.hasError && !settledOffline;
    final averagesSkeleton =
        pageFirstLoad && !averagesAsync.hasError && !settledOffline;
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

    final fixedCards = Column(
      key: _fixedKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _SummaryCard(
          label: 'Saldo tersedia',
          amount: summaryState.value?.balance,
          backgroundColor: AppColors.primary,
          labelColor: Colors.white,
          amountColor: Colors.white,
          isLoading: summarySkeleton,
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
                isLoading: summarySkeleton,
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
                isLoading: summarySkeleton,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (summarySkeleton)
          SkeletonShimmer(
            builder: (context, progress) => AppCard(
              color: AppColors.goldLight,
              child: Row(
                children: [
                  SkeletonShimmer.goldBar(progress, height: 10, width: 70),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: SkeletonShimmer.goldBar(
                        progress,
                        height: 12,
                        width: 100,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          AppCard(
            color: AppColors.goldLight,
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Tabungan',
                    style: TextStyle(
                      color: AppColors.border,
                      fontFamily: 'PressStart2P',
                      fontSize: 10,
                      height: 1.6,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: AnimatedRupiah(
                    motionKey: 'beranda:tabungan',
                    branch: 0,
                    value: summaryState.value?.totalSavings,
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      color: AppColors.primary,
                      fontFamily: 'PressStart2P',
                      fontSize: 12,
                      height: 1.5,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        if (averagesSkeleton)
          const _AveragesSkeleton()
        else
          AppCard(
            child: (averages?.hasCache ?? false) && averages?.data != null
                ? _AveragesContent(data: averages!.data!)
                : const _AveragesUnavailable(),
          ),
        const SizedBox(height: 12),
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
              onPressed: () =>
                  StatefulNavigationShell.of(context).goBranch(1),
              child: const Text('Lihat semua'),
            ),
          ],
        ),
      ],
    );

    final banners = <Widget>[
      if (offlineStatus.isOffline) ...[
        AppCard(
          color: AppColors.goldLight,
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
        HardShadow(
          child: OutlinedButton(
            onPressed: _refresh,
            child: const Text('Coba Lagi'),
          ),
        ),
        const SizedBox(height: 12),
      ],
    ];

    final entries = <Widget>[
      if (recentSkeleton) ...[
        SkeletonShimmer.transactionCards(count: 3),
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
              HardShadow(
                child: OutlinedButton(
                  onPressed: () =>
                      StatefulNavigationShell.of(context).goBranch(2),
                  child: const Text('Catat sekarang'),
                ),
              ),
            ],
          ),
        ),
      ] else if (!recentState.hasError) ...[
        for (int i = 0; i < recentState.value!.length; i++) ...[
          if (i > 0) const SizedBox(height: 12),
          AppCard(
            padding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 2,
            ),
            child: TransactionTile(
              transaction: recentState.value![i],
              queueStatus: queued[recentState.value![i].id]?.status,
              failureReason: queued[recentState.value![i].id]?.failureReason,
            ),
          ),
        ],
      ],
    ];

    return TopLoadingBar(
      active: summaryState.isLoading ||
          recentState.isLoading ||
          profileState.isLoading ||
          averagesAsync.isLoading,
      child: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTopBar(
            title: 'SukuTumbuh',
            action: HardShadow(
              child: OutlinedButton(
                onPressed: () => context.go('/profile'),
                style: OutlinedButton.styleFrom(
                  backgroundColor: AppColors.surface,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  minimumSize: const Size(0, 48),
                ),
                child: const Text('Profil'),
              ),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              key: _refreshIndicatorKey,
              onRefresh: _refresh,
              notificationPredicate: (notification) => notification.depth == 0,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ...banners,
                        if (banners.isNotEmpty) const SizedBox(height: 12),
                      ],
                    ),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final remaining =
                            constraints.maxHeight - (_fixedHeight ?? 0) - 4;
                        if (constraints.maxHeight < 480 ||
                            (_fixedHeight != null && remaining < 120)) {
                          return ListView(
                            controller: _recentScrollController,
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                            children: [
                              fixedCards,
                              const SizedBox(height: 12),
                              ...entries,
                            ],
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onVerticalDragStart: (_) => _fixedDragAccum = 0,
                              onVerticalDragUpdate: (details) {
                                if (!_recentScrollController.hasClients ||
                                    _recentScrollController.offset > 0) {
                                  return;
                                }
                                _fixedDragAccum += details.delta.dy;
                                if (_fixedDragAccum >= 80) {
                                  _refreshIndicatorKey.currentState?.show();
                                }
                              },
                              onVerticalDragEnd: (_) => _fixedDragAccum = 0,
                              onVerticalDragCancel: () => _fixedDragAccum = 0,
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 4, 16, 0),
                                child: fixedCards,
                              ),
                            ),
                            Expanded(
                              child: ListView(
                                controller: _recentScrollController,
                                physics:
                                    const AlwaysScrollableScrollPhysics(),
                                padding:
                                    const EdgeInsets.fromLTRB(16, 0, 16, 24),
                                children: entries,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }
}

class _AveragesTitles extends StatelessWidget {
  const _AveragesTitles();

  @override
  Widget build(BuildContext context) {
    return const Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            'Per pekan',
            style: TextStyle(
              color: AppColors.border,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
        ),
        SizedBox(width: 12),
        Expanded(
          child: Text(
            'Per bulan',
            style: TextStyle(
              color: AppColors.border,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
        ),
      ],
    );
  }
}

class _AveragesUnavailable extends StatelessWidget {
  const _AveragesUnavailable();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _AveragesTitles(),
        SizedBox(height: 8),
        Text(
          'Belum tersedia',
          style: TextStyle(color: AppColors.border),
        ),
      ],
    );
  }
}

class _AveragesSkeleton extends StatelessWidget {
  const _AveragesSkeleton();

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      builder: (context, progress) => AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: SkeletonShimmer.bar(progress, height: 13, width: 70),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SkeletonShimmer.bar(progress, height: 13, width: 70),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonShimmer.bar(progress, height: 13, width: 110),
                      const SizedBox(height: 4),
                      SkeletonShimmer.bar(progress, height: 13, width: 110),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonShimmer.bar(progress, height: 13, width: 110),
                      const SizedBox(height: 4),
                      SkeletonShimmer.bar(progress, height: 13, width: 110),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AveragesContent extends StatelessWidget {
  const _AveragesContent({required this.data});

  final StatisticsViewData data;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _AveragesTitles(),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _AverageLine(
                    label: 'Masuk',
                    amount: data.averageIncomePerWeek,
                    color: AppColors.primary,
                  ),
                  const SizedBox(height: 4),
                  _AverageLine(
                    label: 'Keluar',
                    amount: data.averageExpensePerWeek,
                    color: AppColors.error,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _AverageLine(
                    label: 'Masuk',
                    amount: data.averageIncomePerMonth,
                    color: AppColors.primary,
                  ),
                  const SizedBox(height: 4),
                  _AverageLine(
                    label: 'Keluar',
                    amount: data.averageExpensePerMonth,
                    color: AppColors.error,
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _AverageLine extends StatelessWidget {
  const _AverageLine({
    required this.label,
    required this.amount,
    required this.color,
  });

  final String label;
  final int amount;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          '$label ${formatRupiah(amount)}',
          maxLines: 1,
          style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 13),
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
    this.isLoading = false,
  });

  final String label;
  final int? amount;
  final Color backgroundColor;
  final Color labelColor;
  final Color amountColor;
  final bool compact;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      final onGold = backgroundColor == AppColors.goldLight;
      Widget skeletonBar(double? progress,
              {required double height, required double width}) =>
          onGold
              ? SkeletonShimmer.goldBar(progress, height: height, width: width)
              : SkeletonShimmer.bar(progress, height: height, width: width);
      return SkeletonShimmer(
        builder: (context, progress) => AppCard(
          padding: EdgeInsets.all(compact ? 12 : 16),
          color: backgroundColor,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              skeletonBar(progress, height: 10, width: compact ? 70 : 100),
              const SizedBox(height: 12),
              skeletonBar(
                progress,
                height: compact ? 12 : 16,
                width: compact ? 90 : 130,
              ),
            ],
          ),
        ),
      );
    }
    final estimatedChars = amount == null ? 1 : formatRupiah(amount!).length;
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
            child: AnimatedRupiah(
              motionKey: 'beranda:$label',
              branch: 0,
              value: amount,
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
