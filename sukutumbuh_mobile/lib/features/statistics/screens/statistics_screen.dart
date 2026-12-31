import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/offline/offline_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_top_bar.dart';
import '../../../shared/widgets/animated_value.dart';
import '../../../shared/widgets/hard_shadow.dart';
import '../../../shared/widgets/skeleton_shimmer.dart';
import '../../../shared/widgets/top_loading_bar.dart';
import '../../auth/screens/login_screen.dart';
import '../../transactions/utils/transaction_error_messages.dart';
import '../models/transaction_statistics.dart';
import '../providers/statistics_providers.dart';
import '../utils/statistics_calculator.dart';

class StatisticsScreen extends ConsumerStatefulWidget {
  const StatisticsScreen({super.key});

  @override
  ConsumerState<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends ConsumerState<StatisticsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(statisticsControllerProvider.notifier).load();
      }
    });
  }

  Future<void> _refresh() =>
      ref.read(statisticsControllerProvider.notifier).refreshFromUser();

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(statisticsControllerProvider);
    final offlineStatus = ref.watch(offlineStatusProvider);
    final controller = ref.read(statisticsControllerProvider.notifier);
    final data = state.data;
    final currentMonth = monthOfDate(DateFormatter.todayYmd());
    final canGoNext = state.selectedMonth != currentMonth &&
        shiftMonth(state.selectedMonth, 1).compareTo(currentMonth) <= 0;

    final body = RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          if (state.isLoading && !state.hasLoaded) ...[
            SkeletonShimmer.statisticCards(),
          ] else if (state.error != null) ...[
            const SizedBox.shrink(),
          ] else if (state.offlineUnavailable || data == null) ...[
            AppCard(
              child: const Text(
                'Belum tersedia offline',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.border,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ] else ...[
            _AverageCard(
              label: 'Rata-rata pemasukan',
              amount: state.mode == StatisticsMode.perWeek
                  ? data.averageIncomePerWeek
                  : data.averageIncomePerMonth,
              color: AppColors.primary,
            ),
            const SizedBox(height: 12),
            _AverageCard(
              label: 'Rata-rata pengeluaran',
              amount: state.mode == StatisticsMode.perWeek
                  ? data.averageExpensePerWeek
                  : data.averageExpensePerMonth,
              color: AppColors.error,
            ),
            const SizedBox(height: 8),
            Text(
              state.mode == StatisticsMode.perWeek
                  ? displayPeriodPerWeek(state.selectedMonth, data.today)
                  : displayPeriodPerMonth(
                      state.selectedMonth,
                      data.threeMonthsDivisor,
                    ),
              style: const TextStyle(fontSize: 13, color: AppColors.border),
            ),
            const SizedBox(height: 12),
            _NetCard(
              label: data.isCurrentMonth
                  ? 'Selisih bulan ini'
                  : 'Selisih ${monthNameId(int.parse(state.selectedMonth.split('-')[1]))}',
              net: data.selectedNet,
            ),
            const SizedBox(height: 12),
            AppCard(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Pengeluaran terbesar',
                    style: TextStyle(
                      fontFamily: AppFonts.title,
                      fontSize: 11,
                      color: AppColors.border,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (data.topExpenses.isEmpty)
                    const Text(
                      'Belum ada pengeluaran',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: AppColors.border),
                    )
                  else
                    ...data.topExpenses.map(
                      (expense) => Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _TopExpenseRow(
                          expense: expense,
                          totalExpense: data.selectedTotalExpense,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
        ),
      );

    return TopLoadingBar(
      active: state.isLoading,
      child: SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppTopBar(title: 'Statistik'),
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
                if (state.error != null) ...[
                  ErrorBanner(message: mapTransactionError(state.error!)),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: _refresh,
                    child: const Text('Coba Lagi'),
                  ),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: AppCard(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                children: [
                  IconButton(
                    key: const Key('statistics-prev-month'),
                    onPressed: () => controller.previousMonth(),
                    icon: const Icon(Icons.chevron_left),
                    color: AppColors.border,
                    tooltip: 'Bulan sebelumnya',
                  ),
                  Expanded(
                    child: Text(
                      formatMonthYearId(state.selectedMonth),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleLarge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    key: const Key('statistics-next-month'),
                    onPressed: canGoNext ? () => controller.nextMonth() : null,
                    icon: const Icon(Icons.chevron_right),
                    color: AppColors.border,
                    tooltip: 'Bulan berikutnya',
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: _ModeTabs(
              selected: state.mode,
              onSelected: controller.setMode,
            ),
          ),
          Expanded(child: body),
        ],
      ),
      ),
    );
  }
}

class _ModeTabs extends StatelessWidget {
  const _ModeTabs({required this.selected, required this.onSelected});

  final StatisticsMode selected;
  final ValueChanged<StatisticsMode> onSelected;

  @override
  Widget build(BuildContext context) {
    const options = [
      (mode: StatisticsMode.perWeek, label: 'Per pekan'),
      (mode: StatisticsMode.perMonth, label: 'Per bulan'),
    ];
    return Row(
      children: options.map((option) {
        final isSelected = selected == option.mode;
        return Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: HardShadow(
              child: InkWell(
                key: Key(option.label),
                onTap: () => onSelected(option.mode),
              borderRadius: BorderRadius.circular(AppDecorations.radius),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: isSelected ? AppColors.border : AppColors.surface,
                  borderRadius: BorderRadius.circular(AppDecorations.radius),
                  border: Border.all(
                    color: AppColors.border,
                    width: AppDecorations.borderWidth,
                  ),
                ),
                child: Text(
                  option.label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: isSelected ? Colors.white : AppColors.border,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

class _AverageCard extends StatelessWidget {
  const _AverageCard({
    required this.label,
    required this.amount,
    required this.color,
  });

  final String label;
  final int amount;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 14, color: AppColors.border),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: AnimatedRupiah(
              motionKey: 'statistik:$label',
              branch: 3,
              value: amount,
              maxLines: 1,
              style: TextStyle(
                fontFamily: AppFonts.title,
                fontSize: 18,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NetCard extends StatelessWidget {
  const _NetCard({required this.label, required this.net});

  final String label;
  final int net;

  @override
  Widget build(BuildContext context) {
    final color = net < 0 ? AppColors.error : AppColors.primary;
    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 14, color: AppColors.border),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: AnimatedRupiah(
                motionKey: 'statistik:selisih',
                branch: 3,
                value: net,
                showPositiveSign: true,
                maxLines: 1,
                style: TextStyle(
                  fontFamily: AppFonts.title,
                  fontSize: 14,
                  color: color,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TopExpenseRow extends StatelessWidget {
  const _TopExpenseRow({
    required this.expense,
    required this.totalExpense,
  });

  final StatisticsTopExpense expense;
  final int totalExpense;

  @override
  Widget build(BuildContext context) {
    final percent = totalExpense == 0
        ? 0
        : (expense.amount / totalExpense * 100).round();
    final widthFactor = totalExpense == 0
        ? 0.0
        : (expense.amount / totalExpense).clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                expense.description,
                style: const TextStyle(fontSize: 14, color: AppColors.border),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text.rich(
                TextSpan(
                  style: const TextStyle(fontSize: 13, color: AppColors.border),
                  children: [
                    TextSpan(
                      text: formatRupiah(expense.amount),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    TextSpan(text: ' ($percent%)'),
                  ],
                ),
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          height: 12,
          decoration: BoxDecoration(
            color: AppColors.goldLight,
            borderRadius: BorderRadius.circular(AppDecorations.radius),
            border: Border.all(color: AppColors.border, width: 2),
          ),
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: widthFactor,
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.error,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
