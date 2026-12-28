import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/core/theme/app_colors.dart';
import 'package:sukutumbuh_mobile/core/theme/app_theme.dart';
import 'package:sukutumbuh_mobile/core/utils/date_formatter.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_entry.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_target.dart';
import 'package:sukutumbuh_mobile/features/statistics/models/transaction_statistics.dart';
import 'package:sukutumbuh_mobile/features/statistics/providers/statistics_providers.dart';
import 'package:sukutumbuh_mobile/features/statistics/utils/statistics_calculator.dart';
import 'package:sukutumbuh_mobile/main.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_button.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_card.dart';
import 'package:sukutumbuh_mobile/shared/widgets/hard_shadow.dart';

import 'fakes.dart';
import 'savings_flow_test.dart' as savings;
import 'widget_test.dart';

SavingsTarget reviewTarget() => SavingsTarget(
      id: 't-review',
      name: 'Liburan',
      targetAmount: 1000000,
      savedAmount: 400000,
      createdAt: DateTime(2026, 12, 27),
    );

SavingsEntry reviewEntry(int index) => SavingsEntry(
      id: 'e-review-$index',
      targetId: 't-review',
      type: SavingsEntryType.deposit,
      amount: 10000,
      note: 'Setoran $index',
      date: '2026-12-27',
      createdAt: DateTime(2026, 12, 27, 10, index),
    );

TransactionStatistics reviewStats({
  required String month,
  required String today,
  int income = 300000,
  int expense = 120000,
}) =>
    TransactionStatistics(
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


Future<void> _scrollToText(WidgetTester tester, String text) async {
  final scrollables = find
      .byType(Scrollable, skipOffstage: false)
      .evaluate()
      .whereType<StatefulElement>()
      .map((element) => element.state)
      .whereType<ScrollableState>()
      .toList();
  for (var i = 0; i < 60 && find.text(text).evaluate().isEmpty; i++) {
    var moved = false;
    for (final state in scrollables) {
      final position = state.position;
      if (!position.hasContentDimensions ||
          position.pixels >= position.maxScrollExtent - 1) {
        continue;
      }
      position.jumpTo(
        (position.pixels + 250).clamp(0, position.maxScrollExtent),
      );
      moved = true;
    }
    await tester.pump(const Duration(milliseconds: 16));
    if (!moved) break;
  }
  await settle(tester);
}

void main() {
  late FakeAuthGateway auth;
  late FakeProfileApi api;
  late FakeTransactionsApi txApi;
  late FakeSavingsApi savingsApi;
  late FakeOfflineStore store;
  late FakeConnectivityGateway connectivity;

  setUp(() {
    auth = FakeAuthGateway();
    api = FakeProfileApi(auth);
    txApi = FakeTransactionsApi(auth);
    savingsApi = FakeSavingsApi(auth);
    store = FakeOfflineStore();
    connectivity = FakeConnectivityGateway();
  });

  tearDown(() async {
    connectivity.dispose();
    auth.dispose();
    await Future<void>.delayed(Duration.zero);
  });

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity, savingsApi),
    );
    await settle(tester);
  }

  Future<void> openSavings(WidgetTester tester) async {
    await tester.tap(find.text('Nabung'));
    await settle(tester);
  }

  Future<void> openReviewTarget(WidgetTester tester) async {
    await openSavings(tester);
    await tester.tap(find.text('Liburan').first);
    await savings.settleRoute(tester);
  }

  void seedManyEntries(int count) {
    for (var i = 0; i < count; i++) {
      savingsApi.seedEntry('uid-1', reviewEntry(i));
    }
  }

  testWidgets('OutlinedButton punya latar AppColors.surface di semua state',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Center(
            child: HardShadow(
              child: OutlinedButton(
                onPressed: () {},
                child: const Text('Coba Lagi'),
              ),
            ),
          ),
        ),
      ),
    );

    final themeStyle = AppTheme.light.outlinedButtonTheme.style;
    for (final states in <Set<WidgetState>>[
      <WidgetState>{},
      {WidgetState.disabled},
      {WidgetState.pressed},
      {WidgetState.hovered},
      {WidgetState.focused},
    ]) {
      expect(
        themeStyle?.backgroundColor?.resolve(states),
        AppColors.surface,
        reason: 'latar $states harus surface agar shadow tidak tembus',
      );
    }

    final renderedMaterial = tester
        .widgetList<Material>(find.descendant(
          of: find.byType(OutlinedButton),
          matching: find.byType(Material),
        ))
        .where((material) => material.color == AppColors.surface);
    expect(renderedMaterial, isNotEmpty);
  });

  testWidgets('Menabung: top bar, kartu total goldLight dan tombol emas di bawah, '
      'tanpa heading Target tabungan', (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);
    await openSavings(tester);

    expect(find.text('Menabung'), findsOneWidget);
    expect(find.text('Target tabungan'), findsNothing);

    final totalCard = find.ancestor(
      of: find.text('Total tabungan'),
      matching: find.byType(AppCard),
    );
    expect(tester.widget<AppCard>(totalCard).color, AppColors.goldLight);
    final totalAmount = tester.widget<Text>(
      find.descendant(of: totalCard, matching: find.textContaining('Rp')).first,
    );
    expect(totalAmount.style?.color, AppColors.border);

    final createButton = find.widgetWithText(AppButton, 'Buat target baru');
    final buttonWidget = tester.widget<AppButton>(createButton);
    expect(buttonWidget.backgroundColor, AppColors.gold);
    expect(buttonWidget.foregroundColor, AppColors.border);
    expect(
      tester.getCenter(createButton).dy,
      greaterThan(tester.getCenter(totalCard).dy),
    );
    expect(
      tester.getRect(createButton).bottom,
      lessThanOrEqualTo(
        tester.view.physicalSize.height / tester.view.devicePixelRatio,
      ),
    );
    expect(find.text('Belum ada target'), findsOneWidget);
  });

  testWidgets('Menabung: kartu total dan tombol Buat target baru selebar layar '
      'dikurangi padding 16 kiri-kanan', (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);
    await openSavings(tester);

    final expectedWidth =
        tester.view.physicalSize.width / tester.view.devicePixelRatio - 32;
    final totalCard = find.ancestor(
      of: find.text('Total tabungan'),
      matching: find.byType(AppCard),
    );
    final createButton = find.widgetWithText(AppButton, 'Buat target baru');
    expect(
      tester.getRect(totalCard).width,
      closeTo(expectedWidth, 0.5),
      reason: 'kartu total harus selebar layar dikurangi padding 16+16',
    );
    expect(
      tester.getRect(createButton).width,
      closeTo(expectedWidth, 0.5),
      reason: 'tombol Buat target baru harus selebar layar dikurangi padding 16+16',
    );
  });

  testWidgets('Detail target: judul Target: {nama}, progress emas tinggi 16, '
      'bagian diam tetap saat entri di-scroll', (tester) async {
    savingsApi.seedTarget('uid-1', reviewTarget());
    seedManyEntries(25);
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);
    await openReviewTarget(tester);

    expect(find.text('Target: Liburan'), findsOneWidget);
    expect(find.text('Riwayat'), findsOneWidget);
    expect(find.text('Terkumpul'), findsOneWidget);
    expect(find.widgetWithText(AppButton, 'Setor'), findsOneWidget);
    expect(find.widgetWithText(AppButton, 'Tarik'), findsOneWidget);
    expect(find.text('Ubah target'), findsOneWidget);
    final progress = find.byWidgetPredicate(
      (widget) =>
          widget is Container &&
          widget.constraints?.maxHeight == 16 &&
          widget.decoration is BoxDecoration &&
          (widget.decoration! as BoxDecoration).color == AppColors.surface,
    );
    expect(progress, findsOneWidget);
    final fill = find.descendant(
      of: progress,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Container && widget.color == AppColors.gold,
      ),
    );
    expect(fill, findsOneWidget);

    final fixed = <Finder>[
      find.text('Terkumpul'),
      find.widgetWithText(AppButton, 'Setor'),
      find.text('Ubah target'),
      find.text('Riwayat'),
    ];
    final before = {
      for (final finder in fixed) finder: tester.getCenter(finder),
    };

    await _scrollToText(tester, 'Setoran 0');

    expect(
      savingsApi.calls.any((call) => call.contains('cursor=')),
      isTrue,
      reason: 'scroll sampai bawah harus memicu paginasi halaman berikutnya',
    );
    for (final finder in fixed) {
      expect(
        tester.getCenter(finder),
        before[finder],
        reason: 'bagian diam ${finder.evaluate().first.widget} tidak boleh bergeser',
      );
    }
    expect(find.text('Setoran 0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Layar kecil + font besar: Menabung dan detail target tetap '
      'bisa di-scroll tanpa overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 440);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
    });

    savingsApi.seedTarget('uid-1', reviewTarget());
    seedManyEntries(25);
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view)
            .copyWith(textScaler: TextScaler.linear(1.3)),
        child: buildTestApp(auth, api, txApi, store, connectivity, savingsApi),
      ),
    );
    await settle(tester);
    await openSavings(tester);

    expect(find.text('Menabung'), findsOneWidget);
    expect(
      tester.getRect(find.widgetWithText(AppButton, 'Buat target baru')).bottom,
      lessThanOrEqualTo(
        tester.view.physicalSize.height / tester.view.devicePixelRatio,
      ),
    );
    await scrollUntilFound(tester, find.text('Liburan'));
    expect(find.text('Liburan'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Liburan').first);
    await savings.settleRoute(tester);
    await _scrollToText(tester, 'Setoran 0');
    expect(find.text('Setoran 0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Kartu rata-rata tidak berkedip saat provider dihitung ulang '
      'dan tidak menampilkan data akun lama setelah ganti akun',
      (tester) async {
    final month = monthOfDate(DateFormatter.todayYmd());
    final today = DateFormatter.todayYmd();
    await store.saveCache(
      'uid-1',
      statisticsCacheKey(month),
      jsonEncode(reviewStats(month: month, today: today).toJson()),
    );
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(SukuTumbuhApp)),
    );
    expect(find.text('Rata-rata per pekan'), findsOneWidget);
    expect(find.text('Belum tersedia'), findsNothing);

    container.read(statisticsCacheRevisionProvider.notifier).bump();
    await tester.pump();
    expect(find.text('Belum tersedia'), findsNothing);
    expect(find.text('Rata-rata per pekan'), findsOneWidget);
    await settle(tester);

    connectivity.setConnected(false);
    await auth.signInAs('uid-2', name: 'Budi');
    await settle(tester);
    expect(find.text('Belum tersedia'), findsOneWidget);
    expect(find.text('Masuk Rp75.000'), findsNothing);
  });

  testWidgets('Tombol Profil dan Ubah nama tinggi minimum 48', (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    final profil = find.widgetWithText(OutlinedButton, 'Profil');
    expect(tester.getRect(profil).height, greaterThanOrEqualTo(48));

    await tester.tap(profil);
    await savings.settleRoute(tester);

    final ubahNama = find.widgetWithText(OutlinedButton, 'Ubah nama');
    expect(tester.getRect(ubahNama).height, greaterThanOrEqualTo(48));
  });
}
