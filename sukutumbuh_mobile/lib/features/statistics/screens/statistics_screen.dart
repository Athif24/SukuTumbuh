import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/offline/offline_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../shared/widgets/app_card.dart';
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

    return SafeArea(
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            Text('Statistik', style: Theme.of(context).textTheme.headlineLarge),
            const SizedBox(height: 12),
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
            Row(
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
            const SizedBox(height: 8),
            _ModeTabs(
              selected: state.mode,
              onSelected: controller.setMode,
            ),
            const SizedBox(height: 16),
            if (state.isLoading && !state.hasLoaded) ...[
              const SizedBox(height: 80),
              const Center(child: CircularProgressIndicator()),
              const SizedBox(height: 12),
              const Center(child: Text('Memuat statistik...')),
            ] else if (state.error != null) ...[
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ErrorBanner(message: mapTransactionError(state.error!)),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: _refresh,
                      child: const Text('Coba Lagi'),
                    ),
                  ],
                ),
              ),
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
              Row(
                children: [
                  Expanded(
                    child: _AverageCard(
                      label: 'Rata-rata pemasukan',
                      amount: state.mode == StatisticsMode.perWeek
                          ? data.averageIncomePerWeek
                          : data.averageIncomePerMonth,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _AverageCard(
                      label: 'Rata-rata pengeluaran',
                      amount: state.mode == StatisticsMode.perWeek
                          ? data.averageExpensePerWeek
                          : data.averageExpensePerMonth,
                      color: AppColors.error,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                state.mode == StatisticsMode.perWeek
                    ? displayPeriodPerWeek(state.selectedMonth, data.today)
                    : displayPeriodPerMonth(
                        state.selectedMonth,
                        data.threeMonthsDivisor,
                      ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      data.isCurrentMonth
                          ? 'Selisih bulan ini'
                          : 'Selisih ${monthNameId(int.parse(state.selectedMonth.split('-')[1]))}',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      formatRupiah(data.selectedNet),
                      style: Theme.of(context).textTheme.displayMedium,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                '3 pengeluaran terbesar',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 10),
              if (data.topExpenses.isEmpty)
                AppCard(
                  padding: const EdgeInsets.all(16),
                  child: const Text(
                    'Belum ada pengeluaran',
                    textAlign: TextAlign.center,
                  ),
                )
              else
                ...data.topExpenses.map(
                  (expense) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _TopExpenseCard(
                      expense: expense,
                      totalExpense: data.selectedTotalExpense,
                    ),
                  ),
                ),
            ],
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
            child: InkWell(
              key: Key(option.label),
              onTap: () => onSelected(option.mode),
              borderRadius: BorderRadius.circular(AppDecorations.radius),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: isSelected ? AppColors.primary : AppColors.surface,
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
      color: color,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            formatRupiah(amount),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _TopExpenseCard extends StatelessWidget {
  const _TopExpenseCard({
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

    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  expense.description,
                  style: Theme.of(context).textTheme.bodyMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                formatRupiah(expense.amount),
                style: const TextStyle(
                  color: AppColors.error,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Text(
                '$percent% dari total pengeluaran',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  DateFormatter.displayIdFromYmd(expense.date),
                  textAlign: TextAlign.right,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            height: 8,
            decoration: BoxDecoration(
              color: AppColors.goldLight,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: AppColors.border, width: 1),
            ),
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: widthFactor,
              child: Container(
                decoration: BoxDecoration(
                  color: AppColors.error,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
