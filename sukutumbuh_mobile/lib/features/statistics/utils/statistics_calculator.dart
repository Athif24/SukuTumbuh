import '../../../core/utils/date_formatter.dart';
import '../../transactions/models/queued_transaction.dart';
import '../../transactions/models/transaction.dart';
import '../../transactions/providers/transactions_providers.dart';
import '../models/transaction_statistics.dart';

class StatisticsViewData {
  const StatisticsViewData({
    required this.month,
    required this.today,
    required this.selectedFrom,
    required this.selectedTo,
    required this.weekDivisor,
    required this.selectedTotalIncome,
    required this.selectedTotalExpense,
    required this.threeMonthsFrom,
    required this.threeMonthsTo,
    required this.threeMonthsDivisor,
    required this.threeMonthsTotalIncome,
    required this.threeMonthsTotalExpense,
    required this.topExpenses,
  });

  final String month;
  final String today;
  final String selectedFrom;
  final String selectedTo;
  final int weekDivisor;
  final int selectedTotalIncome;
  final int selectedTotalExpense;
  final String threeMonthsFrom;
  final String threeMonthsTo;
  final int threeMonthsDivisor;
  final int threeMonthsTotalIncome;
  final int threeMonthsTotalExpense;
  final List<StatisticsTopExpense> topExpenses;

  int get selectedNet => selectedTotalIncome - selectedTotalExpense;
  bool get isCurrentMonth => month == monthOfDate(today);

  int get averageIncomePerWeek => roundedAverage(selectedTotalIncome, weekDivisor);
  int get averageExpensePerWeek => roundedAverage(selectedTotalExpense, weekDivisor);
  int get averageIncomePerMonth => roundedAverage(threeMonthsTotalIncome, threeMonthsDivisor);
  int get averageExpensePerMonth =>
      roundedAverage(threeMonthsTotalExpense, threeMonthsDivisor);

  static int roundedAverage(int total, int divisor) {
    if (divisor <= 0) return 0;
    return (total / divisor).round();
  }
}

String monthOfDate(String ymd) => ymd.substring(0, 7);

String monthStart(String month) => '$month-01';

String monthEnd(String month) {
  final parts = month.split('-');
  final year = int.parse(parts[0]);
  final monthNum = int.parse(parts[1]);
  final lastDay = DateTime(year, monthNum + 1, 0).day;
  return '$month-${lastDay.toString().padLeft(2, '0')}';
}

String shiftMonth(String month, int delta) {
  final parts = month.split('-');
  final year = int.parse(parts[0]);
  final monthNum = int.parse(parts[1]);
  final total = year * 12 + (monthNum - 1) + delta;
  final nextYear = total ~/ 12;
  final nextMonth = (total % 12) + 1;
  return '${nextYear.toString().padLeft(4, '0')}-${nextMonth.toString().padLeft(2, '0')}';
}

int monthDiff(String fromMonth, String toMonth) {
  final from = fromMonth.split('-');
  final to = toMonth.split('-');
  final fromYear = int.parse(from[0]);
  final fromMonthNum = int.parse(from[1]);
  final toYear = int.parse(to[0]);
  final toMonthNum = int.parse(to[1]);
  return (toYear * 12 + (toMonthNum - 1)) - (fromYear * 12 + (fromMonthNum - 1));
}

int weekDivisorForMonth(String month, String today) {
  if (month != monthOfDate(today)) return 4;
  final day = int.parse(today.substring(8, 10));
  final value = (day / 7).ceil();
  if (value < 1) return 1;
  if (value > 4) return 4;
  return value;
}

int clampMonthDivisor(String? firstTransactionDate, String selectedMonth) {
  if (firstTransactionDate == null) return 1;
  final firstMonth = monthOfDate(firstTransactionDate);
  if (selectedMonth.compareTo(firstMonth) < 0) return 1;
  final diff = monthDiff(firstMonth, selectedMonth) + 1;
  if (diff <= 1) return 1;
  if (diff >= 3) return 3;
  return diff;
}

String? earliestDate(String? a, String? b) {
  if (a == null) return b;
  if (b == null) return a;
  return a.compareTo(b) <= 0 ? a : b;
}

/// Bulan yang terdampak transaksi pada [date]: bulan itu + 2 bulan sesudahnya.
/// Tidak dibatasi 12 bulan agar penghapusan cache bulan lampau tetap mencakup
/// transaksi lama; pemanggilan request tetap di-cap ke bulan berjalan.
Set<String> monthsAffectedByTransaction(String date) {
  final start = monthOfDate(date);
  return {start, shiftMonth(start, 1), shiftMonth(start, 2)};
}

/// Respons statistik nol untuk bulan sebelum transaksi pertama yang diketahui.
TransactionStatistics zeroTransactionStatistics({
  required String month,
  required String today,
  required String? firstTransactionDate,
}) {
  final to = month == monthOfDate(today) ? today : monthEnd(month);
  return TransactionStatistics(
    month: month,
    today: today,
    firstTransactionDate: firstTransactionDate,
    selected: StatisticsSelected(
      from: monthStart(month),
      to: to,
      totalIncome: 0,
      totalExpense: 0,
    ),
    weekDivisor: weekDivisorForMonth(month, today),
    threeMonths: StatisticsThreeMonths(
      from: monthStart(shiftMonth(month, -2)),
      to: to,
      totalIncome: 0,
      totalExpense: 0,
      divisor: 1,
    ),
    topExpenses: const [],
  );
}

/// Menyelaraskan `firstTransactionDate` (boleh `null` bila semua transaksi
/// dihapus) dan `threeMonths.divisor` pada cache bulan lain tanpa request.
TransactionStatistics withFirstTransactionDate(
  TransactionStatistics cached,
  String? firstTransactionDate,
) =>
    TransactionStatistics(
      month: cached.month,
      today: cached.today,
      firstTransactionDate: firstTransactionDate,
      selected: cached.selected,
      weekDivisor: cached.weekDivisor,
      threeMonths: StatisticsThreeMonths(
        from: cached.threeMonths.from,
        to: cached.threeMonths.to,
        totalIncome: cached.threeMonths.totalIncome,
        totalExpense: cached.threeMonths.totalExpense,
        divisor: clampMonthDivisor(firstTransactionDate, cached.month),
      ),
      topExpenses: cached.topExpenses,
    );

String formatMonthYearId(String month) {
  final parts = month.split('-');
  final monthNum = int.parse(parts[1]);
  return '${monthNameId(monthNum)} ${parts[0]}';
}

String monthNameId(int monthNum) {
  const months = [
    'Januari',
    'Februari',
    'Maret',
    'April',
    'Mei',
    'Juni',
    'Juli',
    'Agustus',
    'September',
    'Oktober',
    'November',
    'Desember',
  ];
  if (monthNum < 1 || monthNum > 12) return '';
  return months[monthNum - 1];
}

String monthShortId(int monthNum) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'Mei',
    'Jun',
    'Jul',
    'Agu',
    'Sep',
    'Okt',
    'Nov',
    'Des',
  ];
  if (monthNum < 1 || monthNum > 12) return '';
  return months[monthNum - 1];
}

String displayDayMonthYear(String ymd) {
  final parsed = DateFormatter.parseYmd(ymd);
  if (parsed == null) return ymd;
  return '${parsed.day} ${monthShortId(parsed.month)} ${parsed.year}';
}

String displayPeriodPerWeek(String month, String today) {
  final from = monthStart(month);
  final to = month == monthOfDate(today) ? today : monthEnd(month);
  final fromDay = int.parse(from.substring(8, 10));
  final toLabel = displayDayMonthYear(to);
  final divisor = weekDivisorForMonth(month, today);
  if (month == monthOfDate(today)) {
    return 'Periode: $fromDay–$toLabel ($divisor pekan berjalan)';
  }
  return 'Periode: $fromDay–$toLabel (dibagi $divisor pekan)';
}

String displayPeriodPerMonth(String selectedMonth, int divisor) {
  final clamped = divisor < 1 ? 1 : (divisor > 3 ? 3 : divisor);
  final startMonth = shiftMonth(selectedMonth, -(clamped - 1));
  final start = startMonth.split('-');
  final end = selectedMonth.split('-');
  final startMonthNum = int.parse(start[1]);
  final endMonthNum = int.parse(end[1]);
  final startYear = start[0];
  final endYear = end[0];
  if (clamped == 1 || startMonth == selectedMonth) {
    return 'Rata-rata 1 bulan: ${monthShortId(endMonthNum)} $endYear';
  }
  final startLabel = startYear == endYear
      ? monthShortId(startMonthNum)
      : '${monthShortId(startMonthNum)} $startYear';
  final endLabel = '${monthShortId(endMonthNum)} $endYear';
  return 'Rata-rata $clamped bulan: $startLabel–$endLabel';
}

StatisticsViewData computeStatisticsView({
  required TransactionStatistics base,
  required List<QueuedTransaction> queue,
  required String today,
}) {
  final month = base.month;
  final selectedFrom = monthStart(month);
  final selectedTo = month == monthOfDate(today) ? today : monthEnd(month);
  final weekDivisor = weekDivisorForMonth(month, today);
  final threeMonthsFrom = monthStart(shiftMonth(month, -2));
  final threeMonthsTo = selectedTo;

  var selectedIncome = base.selected.totalIncome;
  var selectedExpense = base.selected.totalExpense;
  var threeIncome = base.threeMonths.totalIncome;
  var threeExpense = base.threeMonths.totalExpense;

  final pendingExpenses = <_PendingTopExpense>[];
  String? earliestPendingDate;

  for (final item in queue) {
    if (!countsTowardBalance(item.status) || item.serverConfirmed) continue;
    if (item.date.compareTo(today) > 0) continue;
    earliestPendingDate = earliestDate(earliestPendingDate, item.date);

    final inSelected = item.date.compareTo(selectedFrom) >= 0 &&
        item.date.compareTo(selectedTo) <= 0;
    final inThree = item.date.compareTo(threeMonthsFrom) >= 0 &&
        item.date.compareTo(threeMonthsTo) <= 0;

    final incomeDelta = item.type == TransactionType.income ? item.amount : 0;
    final expenseDelta = item.type == TransactionType.expense ? item.amount : 0;

    if (inSelected) {
      selectedIncome += incomeDelta;
      selectedExpense += expenseDelta;
      if (item.type == TransactionType.expense) {
        pendingExpenses.add(_PendingTopExpense(
          id: item.id,
          description: item.description,
          amount: item.amount,
          date: item.date,
          createdAt: item.createdAt,
        ));
      }
    }
    if (inThree) {
      threeIncome += incomeDelta;
      threeExpense += expenseDelta;
    }
  }

  final firstDate = earliestDate(
    base.firstTransactionDate,
    earliestPendingDate,
  );
  final divisor = clampMonthDivisor(firstDate, month);

  final topExpenses = _mergeTopExpenses(
    server: base.topExpenses,
    pending: pendingExpenses,
  );

  return StatisticsViewData(
    month: month,
    today: today,
    selectedFrom: selectedFrom,
    selectedTo: selectedTo,
    weekDivisor: weekDivisor,
    selectedTotalIncome: selectedIncome,
    selectedTotalExpense: selectedExpense,
    threeMonthsFrom: threeMonthsFrom,
    threeMonthsTo: threeMonthsTo,
    threeMonthsDivisor: divisor,
    threeMonthsTotalIncome: threeIncome,
    threeMonthsTotalExpense: threeExpense,
    topExpenses: topExpenses,
  );
}

class _PendingTopExpense {
  const _PendingTopExpense({
    required this.id,
    required this.description,
    required this.amount,
    required this.date,
    required this.createdAt,
  });

  final String id;
  final String description;
  final int amount;
  final String date;
  final DateTime createdAt;
}

List<StatisticsTopExpense> _mergeTopExpenses({
  required List<StatisticsTopExpense> server,
  required List<_PendingTopExpense> pending,
}) {
  // Pertahankan urutan server (sudah memakai created_at di backend).
  // Antrean lokal hanya menambah/mengganti id yang sama, lalu disisipkan
  // berdasarkan amount/date/createdAt tanpa mengacak urutan server.
  final byId = <String, StatisticsTopExpense>{
    for (final item in server) item.id: item,
  };
  final pendingOnly = <_PendingTopExpense>[];
  for (final item in pending) {
    if (byId.containsKey(item.id)) {
      byId[item.id] = StatisticsTopExpense(
        id: item.id,
        description: item.description,
        amount: item.amount,
        date: item.date,
      );
    } else {
      pendingOnly.add(item);
    }
  }

  final merged = <_TopCandidate>[
    for (final item in server)
      if (byId[item.id] != null)
        _TopCandidate(
          item: byId[item.id]!,
          fromServer: true,
          serverIndex: server.indexOf(item),
        ),
  ];

  // Tambahkan item server yang tidak ada di list asli (harusnya tidak terjadi)
  // dan item pending baru.
  final mergedIds = merged.map((e) => e.item.id).toSet();
  for (final item in byId.values) {
    if (!mergedIds.contains(item.id)) {
      merged.add(_TopCandidate(item: item, fromServer: true, serverIndex: 999));
    }
  }
  for (final item in pendingOnly) {
    merged.add(_TopCandidate(
      item: StatisticsTopExpense(
        id: item.id,
        description: item.description,
        amount: item.amount,
        date: item.date,
      ),
      fromServer: false,
      serverIndex: 999,
      pendingCreatedAt: item.createdAt,
    ));
  }

  merged.sort((a, b) {
    final amountCmp = b.item.amount.compareTo(a.item.amount);
    if (amountCmp != 0) return amountCmp;
    final dateCmp = b.item.date.compareTo(a.item.date);
    if (dateCmp != 0) return dateCmp;
    // Nominal+tanggal sama: pertahankan urutan server; pending baru pakai createdAt desc.
    if (a.fromServer && b.fromServer) {
      return a.serverIndex.compareTo(b.serverIndex);
    }
    if (a.fromServer != b.fromServer) {
      // Server lebih dulu saat tie nominal+tanggal agar urutan server stabil.
      return a.fromServer ? -1 : 1;
    }
    final createdCmp = (b.pendingCreatedAt ?? DateTime(0))
        .compareTo(a.pendingCreatedAt ?? DateTime(0));
    if (createdCmp != 0) return createdCmp;
    return b.item.id.compareTo(a.item.id);
  });

  return merged.take(3).map((e) => e.item).toList();
}

class _TopCandidate {
  const _TopCandidate({
    required this.item,
    required this.fromServer,
    required this.serverIndex,
    this.pendingCreatedAt,
  });

  final StatisticsTopExpense item;
  final bool fromServer;
  final int serverIndex;
  final DateTime? pendingCreatedAt;
}
