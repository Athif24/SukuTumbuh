import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/core/theme/app_colors.dart';
import 'package:sukutumbuh_mobile/core/utils/date_formatter.dart';
import 'package:sukutumbuh_mobile/features/auth/screens/login_screen.dart';
import 'package:sukutumbuh_mobile/features/statistics/screens/statistics_screen.dart';
import 'package:sukutumbuh_mobile/features/statistics/utils/statistics_calculator.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';

import '../../fakes.dart';
import '../../widget_test.dart';

TransactionItem tx(
  String id,
  String description,
  int amount, {
  TransactionType type = TransactionType.expense,
  required String date,
  DateTime? createdAt,
}) =>
    TransactionItem(
      id: id,
      type: type,
      amount: amount,
      description: description,
      date: date,
      createdAt: createdAt ?? DateTime(2026, 12, 26, 10),
    );

Future<void> openStatistics(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.bar_chart_outlined));
  await settle(tester);
}

void main() {
  late FakeAuthGateway auth;
  late FakeProfileApi api;
  late FakeTransactionsApi txApi;
  late FakeOfflineStore store;
  late FakeConnectivityGateway connectivity;
  final today = DateFormatter.todayYmd();
  final month = monthOfDate(today);

  setUp(() {
    auth = FakeAuthGateway();
    api = FakeProfileApi(auth);
    txApi = FakeTransactionsApi(auth);
    store = FakeOfflineStore();
    connectivity = FakeConnectivityGateway();
  });

  tearDown(() async {
    connectivity.dispose();
    auth.dispose();
    await Future<void>.delayed(Duration.zero);
  });

  testWidgets('Menampilkan statistik, tab, selisih, dan 3 pengeluaran terbesar',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    txApi.seed('uid-1', [
      tx('t1', 'Sewa', 10000, date: today,
          createdAt: DateTime(2026, 12, 20, 8)),
      tx('t2', 'Makan', 6000, date: today,
          createdAt: DateTime(2026, 12, 21, 8)),
      tx('t3', 'Kopi', 4000, date: today,
          createdAt: DateTime(2026, 12, 22, 8)),
      tx('t4', 'Gaji', 50000, type: TransactionType.income, date: today),
    ]);
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await openStatistics(tester);

    expect(find.text('Statistik'), findsWidgets);
    expect(tester.widget<IconButton>(find.byKey(const Key('statistics-next-month'))).onPressed,
        isNull);
    expect(find.text('Rata-rata pemasukan'), findsOneWidget);
    expect(find.text('Rata-rata pengeluaran'), findsOneWidget);
    expect(find.textContaining('Periode: 1–'), findsOneWidget);
    expect(find.text('Selisih bulan ini'), findsOneWidget);
    expect(find.text('Pengeluaran terbesar'), findsOneWidget);
    expect(find.text('Sewa'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            widget.text.toPlainText() == 'Rp10.000 (50%)',
      ),
      findsOneWidget,
    );
    // Desain baru: angka PressStart2P, selisih "+Rp30.000" hijau.
    final pressStartAmounts = find.byWidgetPredicate(
      (widget) =>
          widget is Text &&
          widget.style?.fontFamily == AppFonts.title &&
          widget.style?.fontSize == 18,
    );
    expect(pressStartAmounts, findsNWidgets(2));
    final net = tester.widget<Text>(
      find.byWidgetPredicate(
        (widget) => widget is Text && widget.data == '+Rp30.000',
      ),
    );
    expect(net.style?.fontFamily, AppFonts.title);
    expect(net.style?.fontSize, 14);
    expect(net.style?.color, AppColors.primary);

    // Per bulan mengubah label periode & rata-rata.
    await tester.tap(find.byKey(const Key('Per bulan')));
    await settle(tester);
    expect(find.textContaining('Rata-rata 1 bulan:'), findsOneWidget);

    // Bulan lalu mengubah label selisih dan mengaktifkan tombol berikutnya.
    await tester.tap(find.byKey(const Key('statistics-prev-month')));
    await settle(tester);
    expect(find.text('Selisih ${monthNameId(int.parse(shiftMonth(month, -1).split('-')[1]))}'),
        findsOneWidget);
    expect(tester.widget<IconButton>(find.byKey(const Key('statistics-next-month'))).onPressed,
        isNotNull);
  });

  testWidgets('Kosong menampilkan Belum ada pengeluaran', (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await openStatistics(tester);

    expect(find.text('Belum ada pengeluaran'), findsOneWidget);
  });

  testWidgets('Error menampilkan tombol Coba Lagi', (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    txApi.statisticsErrorCode = '500';
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await openStatistics(tester);

    expect(find.byType(ErrorBanner), findsWidgets);
    expect(find.text('Coba Lagi'), findsOneWidget);

    txApi.statisticsErrorCode = null;
    await tester.tap(find.text('Coba Lagi'));
    await settle(tester);
    expect(find.text('Belum ada pengeluaran'), findsOneWidget);
  });

  testWidgets('Offline tanpa cache menampilkan Belum tersedia offline',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    connectivity.setConnected(false);
    api.getMeErrorCode = 'network';
    txApi.getSummaryErrorCode = 'network';
    txApi.listErrorCode = 'network';
    txApi.statisticsErrorCode = 'network';
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await openStatistics(tester);

    expect(find.text('Belum tersedia offline'), findsOneWidget);
  });

  testWidgets('Pull-to-refresh tidak mengirim dua request statistik sama',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await openStatistics(tester);
    txApi.calls.removeWhere((c) => c.startsWith('GET /transactions/statistics'));

    final gesture = await tester.startGesture(
      tester.getCenter(
        find.descendant(
          of: find.byType(StatisticsScreen),
          matching: find.byType(RefreshIndicator),
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await gesture.moveBy(const Offset(0, 100));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();

    final statsCalls = txApi.calls
        .where((c) => c.startsWith('GET /transactions/statistics'))
        .toList();
    expect(statsCalls, hasLength(1));
  });

  testWidgets('Selisih negatif berwarna merah tanpa tanda +', (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    txApi.seed('uid-1', [
      tx('out', 'Belanja', 20000, date: today),
      tx('in', 'Gaji', 5000, type: TransactionType.income, date: today),
    ]);
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await openStatistics(tester);

    final net = tester.widget<Text>(
      find.byWidgetPredicate(
        (widget) => widget is Text && widget.data == '-Rp15.000',
      ),
    );
    expect(net.style?.color, AppColors.error);
    expect(find.text('+Rp15.000'), findsNothing);
  });

  testWidgets('Nominal besar Rp999.999.999 tidak overflow di lebar 360',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await auth.signInAs('uid-1', name: 'Andi');
    txApi.seed('uid-1', [
      tx('big-in', 'Gaji besar', 999999999,
          type: TransactionType.income, date: today),
      tx('big-out', 'Sewa besar', 999999999, date: today,
          createdAt: DateTime(2026, 12, 20, 8)),
    ]);
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity),
    );
    await settle(tester);
    await openStatistics(tester);

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Rp999.999.999'), findsWidgets);
  });
}
