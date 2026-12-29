import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/core/theme/app_colors.dart';
import 'package:sukutumbuh_mobile/core/theme/app_theme.dart';
import 'package:sukutumbuh_mobile/core/utils/date_formatter.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_entry.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_target.dart';
import 'package:sukutumbuh_mobile/features/auth/screens/login_screen.dart';
import 'package:sukutumbuh_mobile/features/statistics/models/transaction_statistics.dart';
import 'package:sukutumbuh_mobile/features/statistics/providers/statistics_providers.dart';
import 'package:sukutumbuh_mobile/features/statistics/utils/statistics_calculator.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/main.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_button.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_card.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_top_bar.dart';
import 'package:sukutumbuh_mobile/shared/widgets/hard_shadow.dart';

import 'fakes.dart';
import 'profile_flow_test.dart' as profile;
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
    expect(find.text('Per pekan'), findsOneWidget);
    expect(find.text('Per bulan'), findsOneWidget);
    expect(find.text('Belum tersedia'), findsNothing);

    container.read(statisticsCacheRevisionProvider.notifier).bump();
    await tester.pump();
    expect(find.text('Belum tersedia'), findsNothing);
    expect(find.text('Per pekan'), findsOneWidget);
    expect(find.text('Per bulan'), findsOneWidget);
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

  Future<void> pullDown(WidgetTester tester, Offset start,
      {int steps = 6, double step = 90}) async {
    final gesture = await tester.startGesture(start);
    for (var i = 0; i < steps; i++) {
      await gesture.moveBy(Offset(0, step));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();
    await settle(tester);
  }

  int summaryCalls() => txApi.calls
      .where((c) => c == 'GET /transactions/summary')
      .length;

  Future<void> seedHomeTransactions(int count) async {
    txApi.seed('uid-1', [
      for (var i = 0; i < count; i++)
        TransactionItem(
          id: 'tx-layout-$i',
          type: TransactionType.income,
          amount: 10000 + i,
          description: 'Catatan $i',
          date: '2026-12-28',
          createdAt: DateTime(2026, 12, 28, 12, i),
        ),
    ]);
  }

  testWidgets('Beranda: daftar catatan scroll, kartu di atas tetap diam',
      (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
    });

    await seedHomeTransactions(12);
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    final saldoRect = tester.getRect(find.text('Saldo tersedia'));
    final catatanRect = tester.getRect(find.text('Catatan terbaru'));
    expect(find.byType(RefreshIndicator), findsOneWidget);
    expect(
      tester.widget<RefreshIndicator>(find.byType(RefreshIndicator)).child,
      isA<Column>(),
    );

    await tester.drag(find.byType(ListView).last, const Offset(0, -1600));
    await settle(tester);

    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable, skipOffstage: false).last,
    );
    expect(scrollable.position.pixels, greaterThan(0));
    expect(tester.getRect(find.text('Saldo tersedia')), saldoRect);
    expect(tester.getRect(find.text('Catatan terbaru')), catatanRect);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Beranda: tarik dari kartu Saldo dan dari daftar memicu refresh '
      'sekali, daftar tergulir tidak refresh', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
    });

    await seedHomeTransactions(12);
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    final before = summaryCalls();
    await pullDown(tester, tester.getCenter(find.text('Saldo tersedia')),
        steps: 3, step: 40);
    expect(summaryCalls(), before + 1);

    await pullDown(tester, tester.getCenter(find.byType(ListView).last));
    expect(summaryCalls(), before + 2);

    await tester.drag(find.byType(ListView).last, const Offset(0, -900));
    await settle(tester);
    final scrolledCalls = summaryCalls();
    await pullDown(tester, tester.getCenter(find.byType(ListView).last));
    expect(summaryCalls(), scrolledCalls);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Beranda 320x480 + text scale 1.3 tanpa overflow '
      'dan kartu rata-rata dua kolom', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
    });

    final month = monthOfDate(DateFormatter.todayYmd());
    final today = DateFormatter.todayYmd();
    await store.saveCache(
      'uid-1',
      statisticsCacheKey(month),
      jsonEncode(
        reviewStats(
          month: month,
          today: today,
          income: 999999999,
          expense: 888888888,
        ).toJson(),
      ),
    );
    await seedHomeTransactions(4);
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view)
            .copyWith(textScaler: TextScaler.linear(1.3)),
        child: buildTestApp(auth, api, txApi, store, connectivity, savingsApi),
      ),
    );
    await settle(tester);

    expect(find.text('Per pekan'), findsOneWidget);
    expect(find.text('Per bulan'), findsOneWidget);
    final averagesCard = find.ancestor(
      of: find.text('Per pekan'),
      matching: find.byType(AppCard),
    );
    expect(
      find.descendant(
        of: averagesCard,
        matching: find.byWidgetPredicate(
          (widget) => widget is FittedBox && widget.fit == BoxFit.scaleDown,
        ),
      ),
      findsNWidgets(4),
    );
    expect(tester.takeException(), isNull);
    await scrollUntilFound(tester, find.text('Catatan 3'));
    expect(find.text('Catatan 3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Profil 320x480 + text scale 1.3 tanpa overflow, '
      'tombol Ubah nama turun ke bawah email, Hapus akun di tengah',
      (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
    });

    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view)
            .copyWith(textScaler: TextScaler.linear(1.3)),
        child: buildTestApp(auth, api, txApi, store, connectivity, savingsApi),
      ),
    );
    await settle(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
    await savings.settleRoute(tester);

    final ubahNama = tester.getRect(
      find.widgetWithText(OutlinedButton, 'Ubah nama'),
    );
    final email = tester.getRect(find.text('uid-1@example.com'));
    expect(ubahNama.top, greaterThan(email.bottom));
    expect(ubahNama.height, greaterThanOrEqualTo(48));

    await scrollUntilFound(tester, find.text('Hapus akun'));
    final hapus = tester.getRect(find.text('Hapus akun'));
    expect((hapus.center.dx - 160).abs(), lessThanOrEqualTo(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Status bar transparan dengan ikon gelap di atas latar krem',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    final overlay = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
      find.byType(AnnotatedRegion<SystemUiOverlayStyle>).first,
    );
    expect(overlay.value.statusBarColor, Colors.transparent);
    expect(overlay.value.statusBarIconBrightness, Brightness.dark);
    expect(overlay.value.statusBarBrightness, Brightness.light);
    expect(AppTheme.light.scaffoldBackgroundColor, AppColors.background);
  });

  Future<void> checkSplitLayout(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
    });

    await seedHomeTransactions(12);
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    expect(
      tester.widget<RefreshIndicator>(find.byType(RefreshIndicator)).child,
      isA<Column>(),
    );
    final saldoRect = tester.getRect(find.text('Saldo tersedia'));
    final catatanRect = tester.getRect(find.text('Catatan terbaru'));

    await tester.drag(find.byType(ListView).last, const Offset(0, -1600));
    await settle(tester);
    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable, skipOffstage: false).last,
    );
    expect(scrollable.position.pixels, greaterThan(0));
    expect(tester.getRect(find.text('Saldo tersedia')), saldoRect);
    expect(tester.getRect(find.text('Catatan terbaru')), catatanRect);
    expect(tester.takeException(), isNull);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
    await savings.settleRoute(tester);

    final nameRect = tester.getRect(find.text('Andi'));
    final emailRect = tester.getRect(find.text('uid-1@example.com'));
    final ubahNama = tester.getRect(
      find.widgetWithText(OutlinedButton, 'Ubah nama'),
    );
    expect(ubahNama.left, greaterThan(nameRect.right));
    expect(ubahNama.left, greaterThan(emailRect.right));
    expect(ubahNama.top, lessThan(emailRect.bottom));
    expect(ubahNama.height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
  }

  testWidgets('393x800: Beranda daftar scroll dengan kartu diam, '
      'Ubah nama sejajar dengan nama', (tester) async {
    await checkSplitLayout(tester, const Size(393, 800));
  });

  testWidgets('360x800: Beranda daftar scroll dengan kartu diam, '
      'Ubah nama sejajar dengan nama', (tester) async {
    await checkSplitLayout(tester, const Size(360, 800));
  });

  testWidgets('Beranda: tarik 30px pada kartu Saldo tidak refresh, '
      'tarik 120px memicu refresh', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
    });

    await seedHomeTransactions(12);
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    final before = summaryCalls();
    final saldoCenter = tester.getCenter(find.text('Saldo tersedia'));
    await pullDown(tester, saldoCenter, steps: 3, step: 10);
    expect(summaryCalls(), before);

    await pullDown(tester, saldoCenter, steps: 4, step: 30);
    expect(summaryCalls(), before + 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tabungan: nominal rata kanan, label tetap kiri',
      (tester) async {
    tester.view.physicalSize = const Size(393, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
    });

    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    final card = find.ancestor(
      of: find.text('Tabungan'),
      matching: find.byType(AppCard),
    );
    final cardRect = tester.getRect(card);
    final labelRect = tester.getRect(find.text('Tabungan'));
    final amountRect = tester.getRect(
      find.descendant(of: card, matching: find.text('Rp0')),
    );
    expect(labelRect.left, closeTo(cardRect.left + 14, 1));
    expect(amountRect.right, closeTo(cardRect.right - 14, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Banner offline dan Coba Lagi diam tepat di bawah Top Bar '
      '(layout normal dan layar pendek)', (tester) async {
    for (final size in const [Size(393, 800), Size(320, 480)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      await seedHomeTransactions(8);
      await auth.signInAs('uid-1', name: 'Andi');
      txApi.getSummaryErrorCode = '500';
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData.fromView(tester.view).copyWith(
            textScaler: TextScaler.linear(size.width == 320 ? 1.3 : 1.0),
          ),
          child:
              buildTestApp(auth, api, txApi, store, connectivity, savingsApi),
        ),
      );
      await settle(tester);
      connectivity.setConnected(false);
      await settle(tester);

      final topBarBottom = tester.getRect(find.byType(AppTopBar)).bottom;
      final offlineRect = tester.getRect(find.text('Offline, data terakhir'));
      final errorRect = tester.getRect(
        find.text('Gagal menghubungi server. Coba lagi nanti'),
      );
      final retryRect = tester.getRect(
        find.widgetWithText(OutlinedButton, 'Coba Lagi'),
      );
      expect(offlineRect.top, greaterThanOrEqualTo(topBarBottom));
      expect(offlineRect.top - topBarBottom, lessThan(20));
      expect(errorRect.top, greaterThan(offlineRect.bottom));
      expect(retryRect.top, greaterThan(errorRect.bottom));
      expect(
        retryRect.bottom,
        lessThan(tester.getRect(find.text('Saldo tersedia')).top),
      );

      await tester.drag(find.byType(ListView).last, const Offset(0, -1600));
      await settle(tester);
      expect(tester.getRect(find.text('Offline, data terakhir')), offlineRect);
      expect(
        tester.getRect(find.text('Gagal menghubungi server. Coba lagi nanti')),
        errorRect,
      );
      expect(
        tester.getRect(find.widgetWithText(OutlinedButton, 'Coba Lagi')),
        retryRect,
      );
      expect(tester.takeException(), isNull);

      connectivity.setConnected(true);
      txApi.getSummaryErrorCode = null;
      await tester.pumpWidget(const SizedBox.shrink());
      await settle(tester);
    }
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
  });

  testWidgets('Riwayat: banner offline dan Coba Lagi diam tepat di bawah Top Bar',
      (tester) async {
    tester.view.physicalSize = const Size(393, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
    });

    await seedHomeTransactions(12);
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);
    await tester.tap(find.text('Riwayat'));
    await settle(tester);
    connectivity.setConnected(false);
    await settle(tester);

    final topBarBottom = tester.getRect(find.byType(AppTopBar)).bottom;
    final offlineRect = tester.getRect(find.text('Offline, data terakhir'));
    expect(offlineRect.top - topBarBottom, lessThan(20));
    expect(offlineRect.bottom, lessThan(tester.getRect(find.text('Semua')).top));

    await tester.drag(find.byType(ListView).last, const Offset(0, -1600));
    await settle(tester);
    expect(tester.getRect(find.text('Offline, data terakhir')), offlineRect);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
    connectivity.setConnected(true);
    txApi.listErrorCode = '500';
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity, savingsApi),
    );
    await settle(tester);
    await tester.tap(find.text('Riwayat'));
    await settle(tester);

    final errorRect = tester.getRect(find.byType(ErrorBanner).first);
    final retryRect = tester.getRect(
      find.widgetWithText(OutlinedButton, 'Coba Lagi'),
    );
    expect(
      errorRect.top - tester.getRect(find.byType(AppTopBar)).bottom,
      lessThan(20),
    );
    expect(retryRect.top, greaterThan(errorRect.bottom));
    expect(retryRect.bottom, lessThan(tester.getRect(find.text('Semua')).top));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Menabung: banner offline diam tepat di bawah Top Bar',
      (tester) async {
    tester.view.physicalSize = const Size(393, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
    });

    for (var i = 0; i < 6; i++) {
      savingsApi.seedTarget(
        'uid-1',
        SavingsTarget(
          id: 't-banner-$i',
          name: 'Target $i',
          targetAmount: 1000000,
          savedAmount: 100000,
          createdAt: DateTime(2026, 12, 27),
        ),
      );
    }
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);
    await tester.tap(find.text('Nabung'));
    await settle(tester);
    connectivity.setConnected(false);
    await settle(tester);

    final topBarBottom = tester.getRect(find.byType(AppTopBar)).bottom;
    final offlineRect = tester.getRect(find.text('Offline, data terakhir'));
    expect(offlineRect.top - topBarBottom, lessThan(20));
    expect(
      offlineRect.bottom,
      lessThan(tester.getRect(find.text('Total tabungan')).top),
    );

    await tester.drag(find.byType(ListView).last, const Offset(0, -1600));
    await settle(tester);
    expect(tester.getRect(find.text('Offline, data terakhir')), offlineRect);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Statistik: banner offline dan Coba Lagi diam tepat di bawah Top Bar',
      (tester) async {
    tester.view.physicalSize = const Size(393, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
    });

    await seedHomeTransactions(12);
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);
    await tester.tap(find.text('Statistik'));
    await settle(tester);
    connectivity.setConnected(false);
    await settle(tester);

    final topBarBottom = tester.getRect(find.byType(AppTopBar)).bottom;
    final offlineRect = tester.getRect(find.text('Offline, data terakhir'));
    expect(offlineRect.top - topBarBottom, lessThan(20));
    expect(offlineRect.bottom, lessThan(tester.getRect(find.text('Per pekan')).top));

    await tester.drag(find.byType(ListView).last, const Offset(0, -1600));
    await settle(tester);
    expect(tester.getRect(find.text('Offline, data terakhir')), offlineRect);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await settle(tester);
    connectivity.setConnected(true);
    txApi.statisticsErrorCode = '500';
    await tester.pumpWidget(
      buildTestApp(auth, api, txApi, store, connectivity, savingsApi),
    );
    await settle(tester);
    await tester.tap(find.text('Statistik'));
    await settle(tester);

    final errorRect = tester.getRect(find.byType(ErrorBanner).first);
    final retryRect = tester.getRect(
      find.widgetWithText(OutlinedButton, 'Coba Lagi'),
    );
    expect(
      errorRect.top - tester.getRect(find.byType(AppTopBar)).bottom,
      lessThan(20),
    );
    expect(retryRect.top, greaterThan(errorRect.bottom));
    expect(retryRect.bottom, lessThan(tester.getRect(find.text('Per pekan')).top));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Profil: Coba Lagi saat gagal memuat tepat di bawah Top Bar',
      (tester) async {
    api.getMeErrorCode = '500';
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
    await settle(tester);

    final topBarBottom = tester.getRect(find.byType(AppTopBar).last).bottom;
    final bannerRect = tester.getRect(find.byType(ErrorBanner).last);
    final retryRect = tester.getRect(
      find.widgetWithText(OutlinedButton, 'Coba Lagi').last,
    );
    expect(bannerRect.top - topBarBottom, lessThan(20));
    expect(retryRect.top, greaterThan(bannerRect.bottom));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Back dari Riwayat, Catat, Statistik, Nabung kembali ke Beranda',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    for (final entry in const {
      'Riwayat': '/riwayat',
      'Catat': '/catat',
      'Statistik': '/statistik',
      'Nabung': '/nabung',
    }.entries) {
      await tester.tap(find.text(entry.key));
      await settle(tester);
      expect(profile.location(tester), entry.value);

      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(profile.location(tester), '/');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Back dari halaman detail target ke Nabung lalu Beranda',
      (tester) async {
    savingsApi.seedTarget('uid-1', reviewTarget());
    seedManyEntries(3);
    await auth.signInAs('uid-1', name: 'Andi');
    await pumpApp(tester);

    await openReviewTarget(tester);
    expect(profile.location(tester), '/savings/targets/detail');

    await tester.binding.handlePopRoute();
    await savings.settleRoute(tester);
    expect(profile.location(tester), '/nabung');

    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(profile.location(tester), '/');
    expect(tester.takeException(), isNull);
  });
}
