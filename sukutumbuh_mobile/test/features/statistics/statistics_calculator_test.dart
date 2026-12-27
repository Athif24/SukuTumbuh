import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/features/statistics/models/transaction_statistics.dart';
import 'package:sukutumbuh_mobile/features/statistics/utils/statistics_calculator.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/queued_transaction.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';

TransactionStatistics stats({
  String month = '2026-12',
  String today = '2026-12-27',
  String? firstTransactionDate = '2026-10-05',
  int selectedIncome = 0,
  int selectedExpense = 0,
  int threeIncome = 0,
  int threeExpense = 0,
  int? divisor,
  int? weekDivisor,
  List<StatisticsTopExpense> topExpenses = const [],
}) {
  return TransactionStatistics(
    month: month,
    today: today,
    firstTransactionDate: firstTransactionDate,
    selected: StatisticsSelected(
      from: '2026-12-01',
      to: today,
      totalIncome: selectedIncome,
      totalExpense: selectedExpense,
    ),
    weekDivisor: weekDivisor ?? weekDivisorForMonth(month, today),
    threeMonths: StatisticsThreeMonths(
      from: '2026-10-01',
      to: today,
      totalIncome: threeIncome,
      totalExpense: threeExpense,
      divisor: divisor ?? clampMonthDivisor(firstTransactionDate, month),
    ),
    topExpenses: topExpenses,
  );
}

QueuedTransaction queued(
  String id, {
  required String date,
  int amount = 10000,
  TransactionType type = TransactionType.expense,
  String description = 'Catatan',
  QueueStatus status = QueueStatus.pending,
  bool serverConfirmed = false,
  DateTime? createdAt,
}) {
  final now = createdAt ?? DateTime(2026, 12, 27, 10);
  return QueuedTransaction(
    id: id,
    accountUid: 'uid-A',
    type: type,
    amount: amount,
    description: description,
    date: date,
    status: status,
    attempted: false,
    revision: 1,
    createdAt: now,
    updatedAt: now,
    serverConfirmed: serverConfirmed,
  );
}

void main() {
  group('weekDivisorForMonth', () {
    test('bulan berjalan mengikuti hari today (1,7,8,22,29,31)', () {
      expect(weekDivisorForMonth('2026-12', '2026-12-01'), 1);
      expect(weekDivisorForMonth('2026-12', '2026-12-07'), 1);
      expect(weekDivisorForMonth('2026-12', '2026-12-08'), 2);
      expect(weekDivisorForMonth('2026-12', '2026-12-22'), 4);
      expect(weekDivisorForMonth('2026-12', '2026-12-29'), 4);
      expect(weekDivisorForMonth('2026-12', '2026-12-31'), 4);
    });

    test('bulan lampau selalu dibagi 4 pekan', () {
      expect(weekDivisorForMonth('2026-11', '2026-12-01'), 4);
      expect(weekDivisorForMonth('2026-11', '2026-12-31'), 4);
    });
  });

  group('from/to/divisor dihitung ulang dari today', () {
    test('from/to/weekDivisor tidak memakai nilai cache lama', () {
      final base = stats(
        month: '2026-12',
        today: '2026-12-01',
        firstTransactionDate: null,
        selectedIncome: 21000,
        selectedExpense: 13000,
        threeIncome: 21000,
        threeExpense: 13000,
      );
      final view = computeStatisticsView(
        base: base,
        queue: const [],
        today: '2026-12-27',
      );

      expect(view.selectedFrom, '2026-12-01');
      expect(view.selectedTo, '2026-12-27');
      expect(view.weekDivisor, 4);
      expect(view.threeMonthsFrom, '2026-10-01');
      expect(view.threeMonthsTo, '2026-12-27');
      expect(view.averageIncomePerWeek, 5250);
      expect(view.averageExpensePerWeek, 3250);
      expect(view.selectedNet, 8000);
      expect(view.threeMonthsDivisor, 1);
    });

    test('bulan lampau memakai akhir bulan dan 4 pekan', () {
      final base = stats(
        month: '2026-11',
        today: '2026-11-10',
        selectedIncome: 10000,
        selectedExpense: 1000,
      );
      final view = computeStatisticsView(
        base: base,
        queue: const [],
        today: '2026-12-27',
      );
      expect(view.selectedFrom, '2026-11-01');
      expect(view.selectedTo, '2026-11-30');
      expect(view.weekDivisor, 4);
      expect(view.averageIncomePerWeek, 2500);
      expect(view.averageExpensePerWeek, 250);
      expect(view.threeMonthsFrom, '2026-09-01');
      expect(view.threeMonthsTo, '2026-11-30');
      expect(displayPeriodPerWeek(view.month, view.today),
          'Periode: 1–30 Nov 2026 (dibagi 4 pekan)');
    });

    test('pembulatan rupiah rata-rata per bulan', () {
      final base = stats(
        month: '2026-12',
        today: '2026-12-27',
        firstTransactionDate: '2026-10-01',
        threeIncome: 10000,
        threeExpense: 5000,
      );
      final view = computeStatisticsView(
        base: base,
        queue: const [],
        today: '2026-12-27',
      );
      expect(view.threeMonthsDivisor, 3);
      expect(view.averageIncomePerMonth, 3333);
      expect(view.averageExpensePerMonth, 1667);
      expect(displayPeriodPerMonth(view.month, view.threeMonthsDivisor),
          'Rata-rata 3 bulan: Okt–Des 2026');
    });
  });

  group('divisor dari tanggal tertua', () {
    test('1/2/3 bulan mengikuti firstTransactionDate', () {
      expect(clampMonthDivisor(null, '2026-12'), 1);
      expect(clampMonthDivisor('2026-12-01', '2026-12'), 1);
      expect(clampMonthDivisor('2026-11-30', '2026-12'), 2);
      expect(clampMonthDivisor('2026-10-01', '2026-12'), 3);
      expect(clampMonthDivisor('2026-01-15', '2026-12'), 3);
    });

    test('bulan terpilih sebelum transaksi pertama -> 1', () {
      expect(clampMonthDivisor('2026-11-01', '2026-10'), 1);
    });

    test('antrean lebih tua dari firstTransactionDate menaikkan divisor', () {
      final base = stats(
        month: '2026-12',
        today: '2026-12-27',
        firstTransactionDate: '2026-12-10',
        threeIncome: 9000,
        threeExpense: 0,
      );
      final view = computeStatisticsView(
        base: base,
        queue: [queued('q1', date: '2026-10-15', type: TransactionType.income, amount: 3000)],
        today: '2026-12-27',
      );
      expect(view.threeMonthsDivisor, 3);
      expect(view.averageIncomePerMonth, 4000);
    });
  });

  group('overlay antrean', () {
    test('hanya pending/sending bukan serverConfirmed, date <= today', () {
      final base = stats(
        month: '2026-12',
        today: '2026-12-27',
        firstTransactionDate: '2026-12-01',
        selectedIncome: 10000,
        selectedExpense: 5000,
        threeIncome: 10000,
        threeExpense: 5000,
      );
      final view = computeStatisticsView(
        base: base,
        queue: [
          queued('pending', date: '2026-12-20', type: TransactionType.income, amount: 2000),
          queued('sending', date: '2026-12-21', type: TransactionType.expense, amount: 1000),
          queued('confirmed', date: '2026-12-22', type: TransactionType.expense, amount: 7000,
              serverConfirmed: true),
          queued('failed', date: '2026-12-23', type: TransactionType.expense, amount: 8000,
              status: QueueStatus.failed),
          queued('del', date: '2026-12-24', type: TransactionType.expense, amount: 9000,
              status: QueueStatus.pendingDelete),
          queued('future', date: '2026-12-28', type: TransactionType.expense, amount: 4000),
        ],
        today: '2026-12-27',
      );
      expect(view.selectedTotalIncome, 12000);
      expect(view.selectedTotalExpense, 6000);
      expect(view.threeMonthsTotalIncome, 12000);
      expect(view.threeMonthsTotalExpense, 6000);
      expect(view.selectedNet, 6000);
    });

    test('overlay menambah total 3 bulan tanpa mengubah total selected', () {
      final base = stats(
        month: '2026-12',
        today: '2026-12-27',
        firstTransactionDate: '2026-10-01',
        selectedIncome: 10000,
        selectedExpense: 5000,
        threeIncome: 20000,
        threeExpense: 9000,
      );
      final view = computeStatisticsView(
        base: base,
        queue: [
          queued('nov', date: '2026-11-15', type: TransactionType.expense, amount: 1000),
        ],
        today: '2026-12-27',
      );
      expect(view.selectedTotalExpense, 5000);
      expect(view.threeMonthsTotalExpense, 10000);
      expect(view.averageExpensePerMonth, 3333);
    });
  });

  group('top 3 pengeluaran', () {
    test('pertahankan urutan server saat nominal dan tanggal sama', () {
      final base = stats(
        topExpenses: [
          const StatisticsTopExpense(id: 'z-server', description: 'A', amount: 9000, date: '2026-12-10'),
          const StatisticsTopExpense(id: 'a-server', description: 'B', amount: 9000, date: '2026-12-10'),
          const StatisticsTopExpense(id: 'm-server', description: 'C', amount: 5000, date: '2026-12-09'),
        ],
      );
      final view = computeStatisticsView(
        base: base,
        queue: [
          queued('new-q', date: '2026-12-10', amount: 9000, description: 'Baru',
              createdAt: DateTime(2026, 12, 27, 12)),
        ],
        today: '2026-12-27',
      );
      expect(view.topExpenses.map((e) => e.id).toList(),
          ['z-server', 'a-server', 'new-q']);
    });

    test('dedupe per id dan hanya ambil 3 terbesar', () {
      final base = stats(
        selectedExpense: 30000,
        topExpenses: [
          const StatisticsTopExpense(id: 's1', description: 'Lama', amount: 10000, date: '2026-12-01'),
          const StatisticsTopExpense(id: 's2', description: 'Dua', amount: 8000, date: '2026-12-02'),
          const StatisticsTopExpense(id: 's3', description: 'Tiga', amount: 6000, date: '2026-12-03'),
        ],
      );
      final view = computeStatisticsView(
        base: base,
        queue: [
          queued('s1', date: '2026-12-01', amount: 12000, description: 'Diedit'),
          queued('q-new', date: '2026-12-05', amount: 15000, description: 'Baru'),
          queued('q-small', date: '2026-12-06', amount: 1000, description: 'Kecil'),
        ],
        today: '2026-12-27',
      );
      expect(view.topExpenses.map((e) => e.id).toList(), ['q-new', 's1', 's2']);
      expect(view.topExpenses[1].description, 'Diedit');
    });

    test('empty menghasilkan daftar kosong', () {
      final view = computeStatisticsView(
        base: stats(),
        queue: const [],
        today: '2026-12-27',
      );
      expect(view.topExpenses, isEmpty);
    });
  });

  test('label periode dan selisih', () {
    expect(displayPeriodPerWeek('2026-12', '2026-12-27'),
        'Periode: 1–27 Des 2026 (4 pekan berjalan)');
    expect(displayPeriodPerMonth('2026-12', 1),
        'Rata-rata 1 bulan: Des 2026');
    expect(monthNameId(11), 'November');
  });

  group('helper muat statistik offline', () {
    test('monthsAffectedByTransaction mencakup bulan itu + 2 sesudahnya tanpa cap', () {
      expect(monthsAffectedByTransaction('2026-12-27'), {'2026-12', '2027-01', '2027-02'});
      expect(monthsAffectedByTransaction('2026-01-15'), {'2026-01', '2026-02', '2026-03'});
      expect(monthsAffectedByTransaction('2025-11-30'), {'2025-11', '2025-12', '2026-01'});
    });

    test('zeroTransactionStatistics menghasilkan total 0 dan divisor 1', () {
      final zero = zeroTransactionStatistics(
        month: '2026-11',
        today: '2026-12-27',
        firstTransactionDate: '2026-12-10',
      );
      expect(zero.selected.totalIncome, 0);
      expect(zero.selected.totalExpense, 0);
      expect(zero.selected.from, '2026-11-01');
      expect(zero.selected.to, '2026-11-30');
      expect(zero.threeMonths.divisor, 1);
      expect(zero.topExpenses, isEmpty);
      expect(zero.firstTransactionDate, '2026-12-10');
    });

    test('withFirstTransactionDate menerima tanggal mundur, maju, dan null', () {
      final cached = stats(month: '2026-12', firstTransactionDate: '2026-12-10',
          threeExpense: 9000, divisor: 1);
      expect(withFirstTransactionDate(cached, '2026-10-05').threeMonths.divisor, 3);
      expect(withFirstTransactionDate(cached, '2026-11-20').threeMonths.divisor, 2);
      expect(withFirstTransactionDate(cached, null).threeMonths.divisor, 1);
      expect(withFirstTransactionDate(cached, null).firstTransactionDate, isNull);
      expect(withFirstTransactionDate(cached, '2026-10-05').threeMonths.totalExpense, 9000);
    });
  });
}
