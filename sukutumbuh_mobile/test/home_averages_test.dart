import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sukutumbuh_mobile/core/offline/offline_providers.dart';
import 'package:sukutumbuh_mobile/core/utils/date_formatter.dart';
import 'package:sukutumbuh_mobile/features/auth/providers/auth_providers.dart';
import 'package:sukutumbuh_mobile/features/statistics/models/transaction_statistics.dart';
import 'package:sukutumbuh_mobile/features/statistics/providers/statistics_providers.dart';
import 'package:sukutumbuh_mobile/features/statistics/utils/statistics_calculator.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';

import 'fakes.dart';

void main() {
  late FakeAuthGateway auth;
  late FakeOfflineStore store;
  late FakeTransactionsApi txApi;

  setUp(() async {
    auth = FakeAuthGateway();
    store = FakeOfflineStore();
    txApi = FakeTransactionsApi(auth);
    await auth.signInAs('uid-1', name: 'Andi');
  });

  tearDown(() async {
    auth.dispose();
  });

  ProviderContainer makeContainer() {
    final container = ProviderContainer(
      overrides: [
        authGatewayProvider.overrideWithValue(auth),
        offlineStoreProvider.overrideWithValue(store),
        transactionsApiProvider.overrideWithValue(txApi),
        connectivityGatewayProvider.overrideWithValue(FakeConnectivityGateway()),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  TransactionStatistics statsForCurrentMonth({int income = 100000, int expense = 50000}) {
    final month = monthOfDate(DateFormatter.todayYmd());
    final today = DateFormatter.todayYmd();
    return TransactionStatistics(
      month: month,
      today: today,
      firstTransactionDate: '$month-01',
      selected: StatisticsSelected(
        from: '$month-01',
        to: today,
        totalIncome: income,
        totalExpense: expense,
      ),
      weekDivisor: 4,
      threeMonths: StatisticsThreeMonths(
        from: '$month-01',
        to: today,
        totalIncome: income,
        totalExpense: expense,
        divisor: 1,
      ),
      topExpenses: const [],
    );
  }

  test('rata-rata Beranda baca cache bulan berjalan dan hitung rata-rata', () async {
    final month = monthOfDate(DateFormatter.todayYmd());
    await store.saveCache(
      'uid-1',
      statisticsCacheKey(month),
      jsonEncode(statsForCurrentMonth(income: 300000, expense: 120000).toJson()),
    );

    final container = makeContainer();
    await container.read(homeAveragesProvider.future);

    final state = container.read(homeAveragesProvider).value!;
    expect(state.hasCache, isTrue);
    expect(state.data, isNotNull);
    expect(state.data!.selectedTotalIncome, 300000);
    expect(state.data!.selectedTotalExpense, 120000);
    expect(state.data!.averageIncomePerMonth, 300000);
  });

  test('bulan yang dipilih di Statistik tidak memengaruhi rata-rata Beranda', () async {
    final currentMonth = monthOfDate(DateFormatter.todayYmd());
    final otherMonth = shiftMonth(currentMonth, -1);
    final otherEnd = monthEnd(otherMonth);
    await store.saveCache(
      'uid-1',
      statisticsCacheKey(currentMonth),
      jsonEncode(statsForCurrentMonth(income: 100000, expense: 40000).toJson()),
    );
    await store.saveCache(
      'uid-1',
      statisticsCacheKey(otherMonth),
      jsonEncode(TransactionStatistics(
        month: otherMonth,
        today: DateFormatter.todayYmd(),
        firstTransactionDate: '$otherMonth-01',
        selected: StatisticsSelected(
          from: '$otherMonth-01',
          to: otherEnd,
          totalIncome: 999999,
          totalExpense: 888888,
        ),
        weekDivisor: 4,
        threeMonths: StatisticsThreeMonths(
          from: '$otherMonth-01',
          to: otherEnd,
          totalIncome: 999999,
          totalExpense: 888888,
          divisor: 1,
        ),
        topExpenses: const [],
      ).toJson()),
    );

    final container = makeContainer();
    await container.read(homeAveragesProvider.future);

    // ubah bulan Statistik
    await container.read(statisticsControllerProvider.notifier).previousMonth();
    await Future<void>.delayed(const Duration(milliseconds: 200));

    final home = container.read(homeAveragesProvider).value!;
    expect(home.data, isNotNull);
    expect(home.data!.month, currentMonth);
    expect(home.data!.selectedTotalIncome, 100000);
    expect(home.data!.selectedTotalExpense, 40000);
  });

  test('rata-rata Beranda diperbarui setelah antrean berubah (overlay queue)', () async {
    final month = monthOfDate(DateFormatter.todayYmd());
    await store.saveCache(
      'uid-1',
      statisticsCacheKey(month),
      jsonEncode(statsForCurrentMonth(income: 100000, expense: 0).toJson()),
    );

    final container = makeContainer();
    await container.read(homeAveragesProvider.future);
    expect(container.read(homeAveragesProvider).value!.data, isNotNull);
    expect(container.read(homeAveragesProvider).value!.data!.selectedTotalIncome, 100000);

    // tambah antrean create income untuk bulan berjalan
    await store.enqueue(
      uid: 'uid-1',
      id: 'q1',
      type: TransactionType.income,
      amount: 50000,
      description: 'Bonus',
      date: DateFormatter.todayYmd(),
      now: DateTime.now(),
    );
    // simulasi bump revisi antrean (seperti yang dilakukan sync controller)
    container.read(queueRevisionProvider.notifier).bump();
    final home = await container.read(homeAveragesProvider.future);
    expect(home.data, isNotNull);
    expect(home.data!.selectedTotalIncome, 150000);
  });

  test('rata-rata Beranda diperbarui setelah simpan online (revisi cache) dan tetap terbaca saat offline', () async {
    final month = monthOfDate(DateFormatter.todayYmd());
    await store.saveCache(
      'uid-1',
      statisticsCacheKey(month),
      jsonEncode(statsForCurrentMonth(income: 100000, expense: 20000).toJson()),
    );

    final container = makeContainer();
    var home = await container.read(homeAveragesProvider.future);
    expect(home.data!.selectedTotalIncome, 100000);

    // Simulasi simpan online: cache statistik diperbarui lalu revisi cache dibump.
    await store.saveCache(
      'uid-1',
      statisticsCacheKey(month),
      jsonEncode(statsForCurrentMonth(income: 180000, expense: 20000).toJson()),
    );
    container.read(statisticsCacheRevisionProvider.notifier).bump();
    home = await container.read(homeAveragesProvider.future);
    expect(home.hasCache, isTrue);
    expect(home.data!.selectedTotalIncome, 180000);

    // Saat offline: provider tetap hanya-baca dari cache (tanpa fetch).
    // (Tidak ada panggilan API di provider ini; cache masih ada.)
    home = await container.read(homeAveragesProvider.future);
    expect(home.hasCache, isTrue);
    expect(home.data!.selectedTotalIncome, 180000);
  });
}
