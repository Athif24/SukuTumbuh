import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:sukutumbuh_mobile/core/theme/app_colors.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_entry.dart';
import 'package:sukutumbuh_mobile/features/savings/models/savings_target.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/shared/motion/app_motion.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_card.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_top_bar.dart';
import 'package:sukutumbuh_mobile/shared/widgets/hard_shadow.dart';
import 'package:sukutumbuh_mobile/shared/widgets/skeleton_shimmer.dart';
import 'package:sukutumbuh_mobile/shared/widgets/top_loading_bar.dart';

import 'fakes.dart';
import 'widget_test.dart';

String currentLocation(WidgetTester tester) =>
    (tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig
            as GoRouter)
        .state
        .matchedLocation;

class GatedSavingsApi extends FakeSavingsApi {
  GatedSavingsApi(super.auth);

  Completer<void>? targetsGate;

  @override
  Future<List<SavingsTarget>> getTargets() async {
    if (targetsGate != null) await targetsGate!.future;
    return super.getTargets();
  }
}

Finder shadowTransformOf(Finder target) => find
    .descendant(
      of: find.ancestor(of: target, matching: find.byType(HardShadow)),
      matching: find.byType(Transform),
    )
    .first;

Offset translateOf(WidgetTester tester, Finder target) {
  final translation = tester
      .widget<Transform>(shadowTransformOf(target))
      .transform
      .getTranslation();
  return Offset(translation.x, translation.y);
}

void main() {
  late FakeAuthGateway auth;
  late FakeProfileApi api;
  late FakeTransactionsApi txApi;
  late GatedSavingsApi savingsApi;
  late FakeOfflineStore store;
  late FakeConnectivityGateway connectivity;

  setUp(() {
    auth = FakeAuthGateway();
    api = FakeProfileApi(auth);
    txApi = FakeTransactionsApi(auth);
    savingsApi = GatedSavingsApi(auth);
    store = FakeOfflineStore();
    connectivity = FakeConnectivityGateway();

    txApi.seed('uid-1', [
      TransactionItem(
        id: 'tx-1',
        type: TransactionType.income,
        amount: 150000,
        description: 'Gaji Bulanan',
        date: '2026-12-28',
        createdAt: DateTime(2026, 12, 28, 10),
      ),
    ]);
    savingsApi.seedTarget(
      'uid-1',
      SavingsTarget(
        id: 't-1',
        name: 'Liburan',
        targetAmount: 1000000,
        savedAmount: 250000,
        createdAt: DateTime(2026, 12, 27),
      ),
    );
    savingsApi.seedEntry(
      'uid-1',
      SavingsEntry(
        id: 'e-1',
        targetId: 't-1',
        type: SavingsEntryType.deposit,
        amount: 50000,
        note: 'Setoran awal',
        date: '2026-12-28',
        createdAt: DateTime(2026, 12, 28, 11),
      ),
    );
  });

  tearDown(() async {
    connectivity.dispose();
    auth.dispose();
    await Future<void>.delayed(Duration.zero);
  });

  Future<void> signInAndPump(
    WidgetTester tester, {
    bool reduceMotion = false,
  }) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: buildTestApp(auth, api, txApi, store, connectivity, savingsApi),
      ),
    );
    await settle(tester);
  }

  group('Langkah 1c/1b/1a: efek tekan tab, filter, dan riwayat setor/tarik', () {
    testWidgets(
      'Catat: tab Pengeluaran/Pemasukan memakai HardShadow, sekali ketuk berpindah, '
      'geser membatalkan',
      (tester) async {
        await signInAndPump(tester);
        await tester.tap(find.text('Catat'));
        await settle(tester);

        final expense = find.text('Pengeluaran');
        final income = find.text('Pemasukan');
        expect(find.ancestor(of: expense, matching: find.byType(HardShadow)),
            findsOneWidget);
        expect(find.ancestor(of: income, matching: find.byType(HardShadow)),
            findsOneWidget);

        Finder chipContainer(Finder label) => find
            .ancestor(
              of: label,
              matching: find.byWidgetPredicate(
                (w) => w is Container && w.decoration is BoxDecoration,
              ),
            )
            .first;

        final gesture = await tester.startGesture(tester.getCenter(income));
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 50));
        expect(translateOf(tester, income), isNot(Offset.zero));
        await gesture.moveBy(const Offset(0, -30));
        await tester.pump(const Duration(milliseconds: 16));
        expect(translateOf(tester, income), Offset.zero);
        await gesture.up();
        await settle(tester);
        expect(
          (tester.widget<Container>(chipContainer(income)).decoration
                  as BoxDecoration)
              .color,
          AppColors.surface,
        );

        await tester.tap(income);
        await settle(tester);
        expect(
          (tester.widget<Container>(chipContainer(income)).decoration
                  as BoxDecoration)
              .color,
          AppColors.primary,
        );
      },
    );

    testWidgets(
      'Filter Riwayat & selector Statistik sudah memakai HardShadow',
      (tester) async {
        await signInAndPump(tester);
        await tester.tap(find.text('Riwayat'));
        await settle(tester);
        for (final label in ['Semua', 'Masuk', 'Keluar']) {
          expect(
            find.ancestor(
              of: find.text(label),
              matching: find.byType(HardShadow),
            ),
            findsOneWidget,
            reason: 'Filter $label belum memakai HardShadow',
          );
        }

        await tester.tap(find.text('Statistik'));
        await settle(tester);
        for (final label in ['Per pekan', 'Per bulan']) {
          expect(
            find.ancestor(
              of: find.text(label),
              matching: find.byType(HardShadow),
            ),
            findsOneWidget,
            reason: 'Selector $label belum memakai HardShadow',
          );
        }
      },
    );

    testWidgets(
      'Detail Target: riwayat setor/tarik memakai HardShadow, sekali ketuk terbuka, '
      'geser membatalkan',
      (tester) async {
        await signInAndPump(tester);
        await tester.tap(find.text('Nabung'));
        await settle(tester);
        await tester.tap(find.text('Liburan').first);
        await settle(tester);
        expect(currentLocation(tester), '/savings/targets/detail');

        final tile = find.text('Setoran awal');
        expect(
          find.ancestor(of: tile, matching: find.byType(HardShadow)),
          findsOneWidget,
        );

        const sheetMessage = 'Entri tidak dapat diubah. Hapus lalu catat ulang bila perlu.';
        final gesture = await tester.startGesture(tester.getCenter(tile));
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 50));
        expect(translateOf(tester, tile), isNot(Offset.zero));
        await gesture.moveBy(const Offset(0, -30));
        await tester.pump(const Duration(milliseconds: 16));
        expect(translateOf(tester, tile), Offset.zero);
        await gesture.up();
        await settle(tester);
        expect(find.text(sheetMessage), findsNothing);

        await tester.tap(tile);
        await settle(tester);
        expect(find.text(sheetMessage), findsOneWidget);
      },
    );

    testWidgets('Reduce motion: tab Catat & riwayat Detail Target tetap sekali ketuk',
        (tester) async {
      await signInAndPump(tester, reduceMotion: true);
      await tester.tap(find.text('Catat'));
      await settle(tester);

      final income = find.text('Pemasukan');
      final gesture = await tester.startGesture(tester.getCenter(income));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 50));
      expect(translateOf(tester, income), Offset.zero);
      await gesture.up();
      await settle(tester);
    });
  });

  group('Langkah 4: skeleton shimmer finite ~30 detik', () {
    testWidgets('Shimmer berulang finite lalu berhenti; reduce motion diam',
        (tester) async {
      expect(
        AppMotion.shimmerCycles * AppMotion.shimmerCycle.inMilliseconds,
        inInclusiveRange(28000, 32000),
      );

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: false),
          child: MaterialApp(
            home: Scaffold(
              body: SkeletonShimmer(
                builder: (context, progress) =>
                    SkeletonShimmer.bar(progress, height: 12, width: 80),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      final bar = tester.widget<Container>(find.byType(Container).last);
      expect((bar.decoration as BoxDecoration).gradient, isNotNull);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: Scaffold(
              body: SkeletonShimmer(
                builder: (context, progress) =>
                    SkeletonShimmer.bar(progress, height: 12, width: 80),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final staticBar = tester.widget<Container>(find.byType(Container).last);
      expect((staticBar.decoration as BoxDecoration).gradient, isNull);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  });

  group('Langkah 4: skeleton menggantikan spinner di 4 layar utama', () {
    testWidgets('Beranda: skeleton saat recent loading, hilang saat data tampil',
        (tester) async {
      final gate = Completer<void>();
      txApi.listGates.add(
        GatedRequest(gate, where: (call) => call.limit == 5),
      );
      await signInAndPump(tester);

      expect(find.byType(SkeletonShimmer), findsWidgets);
      expect(find.text('Belum ada catatan'), findsNothing);

      gate.complete();
      await settle(tester);
      expect(find.byType(SkeletonShimmer), findsNothing);
      expect(find.text('Gaji Bulanan'), findsWidgets);
    });

    testWidgets('Riwayat: skeleton saat loading, berhenti saat data/error tampil',
        (tester) async {
      final gate = Completer<void>();
      txApi.listGates.add(
        GatedRequest(gate, where: (call) => call.cursor == null && call.limit == 20),
      );
      await signInAndPump(tester);
      await tester.tap(find.text('Riwayat'));
      await settle(tester);

      // Lama: expect(find.text('Memuat riwayat...'), findsOneWidget);
      // Baru: teks loading dihapus; status loading ditandai 3 kartu skeleton.
      expect(find.byType(SkeletonShimmer), findsNWidgets(3));
      expect(find.text('Belum ada catatan'), findsNothing);
      expect(find.text('Belum ada transaksi'), findsNothing);

      gate.complete();
      await settle(tester);
      expect(find.byType(SkeletonShimmer), findsNothing);
      expect(find.text('Gaji Bulanan'), findsWidgets);
    });

    testWidgets('Riwayat: error saat loading menghentikan skeleton',
        (tester) async {
      txApi.listErrorCode = '500';
      await signInAndPump(tester);
      await tester.tap(find.text('Riwayat'));
      await settle(tester);

      expect(find.byType(SkeletonShimmer), findsNothing);
      // Lama: expect(find.text('Memuat riwayat...'), findsNothing);
      // Baru: error tampil menggantikan seluruh indikator loading.
      expect(find.text('Coba Lagi'), findsWidgets);
      expect(find.text('Belum ada catatan'), findsNothing);
    });

    testWidgets('Menabung: skeleton saat target loading, hilang saat data tampil',
        (tester) async {
      final gate = Completer<void>();
      savingsApi.targetsGate = gate;
      await signInAndPump(tester);
      await tester.tap(find.text('Nabung'));
      await settle(tester);

      expect(find.byType(SkeletonShimmer), findsWidgets);
      expect(find.text('Belum ada target'), findsNothing);

      gate.complete();
      await settle(tester);
      expect(find.byType(SkeletonShimmer), findsNothing);
      expect(find.text('Liburan'), findsWidgets);
    });

    testWidgets('Statistik: skeleton saat loading, hilang saat data tampil',
        (tester) async {
      final gate = Completer<void>();
      txApi.statisticsGate = gate;
      await signInAndPump(tester);
      await tester.tap(find.text('Statistik'));
      await settle(tester);

      // Lama: expect(find.text('Memuat statistik...'), findsOneWidget);
      // Baru: teks loading dihapus; 4 kartu skeleton (termasuk Pengeluaran terbesar).
      expect(find.byType(SkeletonShimmer), findsNWidgets(4));
      expect(find.text('Belum tersedia offline'), findsNothing);

      gate.complete();
      await settle(tester);
      expect(find.byType(SkeletonShimmer), findsNothing);
      expect(find.text('Rata-rata pemasukan'), findsOneWidget);
    });

    testWidgets('Skeleton memakai AppCard dengan border tema', (tester) async {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SkeletonShimmer.transactionCards(count: 2),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(AppCard), findsNWidgets(2));
      for (final element in find.byType(AppCard).evaluate()) {
        expect((element.widget as AppCard).color, AppColors.surface);
      }
    });
  });

  group('Langkah 5: skeleton kartu Profil, ringkasan Beranda, Total Menabung', () {
    testWidgets('Profil: skeleton berbentuk AppCard saat memuat, hilang saat data tampil',
        (tester) async {
      final gate = Completer<void>();
      api.getMeGate = gate;
      await signInAndPump(tester);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
      await settle(tester);

      // Lama: findsOneWidget untuk SkeletonShimmer & AppCard (hanya kartu identitas).
      // Baru: identitas + Pengingat harian + Aplikasi = 3 kartu skeleton bersamaan.
      expect(find.byType(SkeletonShimmer), findsNWidgets(3));
      expect(
        find.descendant(
          of: find.byType(SkeletonShimmer),
          matching: find.byType(AppCard),
        ),
        findsNWidgets(3),
      );
      expect(find.text('Pengingat harian'), findsOneWidget);
      expect(find.text('Aplikasi'), findsOneWidget);
      expect(find.text('Nama belum diisi'), findsNothing);
      expect(find.text('Ubah nama'), findsNothing);

      gate.complete();
      await settle(tester);
      expect(find.byType(SkeletonShimmer), findsNothing);
      expect(find.text('Andi'), findsOneWidget);
      expect(find.text('Ubah nama'), findsOneWidget);
    });

    testWidgets('Profil: gagal memuat menghentikan skeleton dan menampilkan Coba Lagi',
        (tester) async {
      api.getMeErrorCode = '500';
      await signInAndPump(tester);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
      await settle(tester);

      expect(find.byType(SkeletonShimmer), findsNothing);
      expect(find.text('Coba Lagi'), findsWidgets);
    });

    testWidgets('Menabung: kartu Total tabungan skeleton saat summary memuat',
        (tester) async {
      final gate = Completer<void>();
      txApi.summaryGates.add(gate);
      await signInAndPump(tester);
      await tester.tap(find.text('Nabung'));
      await settle(tester);

      // Lama: find.ancestor(of: find.text('Total tabungan'), matching: find.byType(AppCard))
      // Baru: label ikut skeleton saat pemuatan pertama, jadi kartu dicari lewat Key.
      final totalCard = find.byKey(const Key('total-savings-card'));
      expect(
        find.descendant(of: totalCard, matching: find.byType(SkeletonShimmer)),
        findsOneWidget,
      );
      expect(find.text('Rp0'), findsNothing);

      gate.complete();
      await settle(tester);
      expect(
        find.descendant(of: totalCard, matching: find.byType(SkeletonShimmer)),
        findsNothing,
      );
      expect(find.text('Rp0'), findsOneWidget);
    });
  });

  group('Langkah 5: Top Loading Bar tipis reusable', () {
    Finder barOverlay() => find.descendant(
          of: find.byType(TopLoadingBar),
          matching: find.byWidgetPredicate(
            (w) => w is IgnorePointer && w.ignoring,
          ),
        );

    testWidgets('4 px di bawah status bar, tidak menggeser layout, finite, reduce motion diam',
        (tester) async {
      expect(
        AppMotion.shimmerCycles * AppMotion.shimmerCycle.inMilliseconds,
        inInclusiveRange(28000, 32000),
      );

      Widget buildScenario(bool active, bool reduceMotion) => MediaQuery(
            data: MediaQueryData(
              disableAnimations: reduceMotion,
              padding: const EdgeInsets.only(top: 24),
            ),
            child: MaterialApp(
              home: Scaffold(
                body: TopLoadingBar(
                  active: active,
                  child: const Column(
                    children: [Text('Konten')],
                  ),
                ),
              ),
            ),
          );

      await tester.pumpWidget(buildScenario(false, false));
      await tester.pump();
      final contentTop = tester.getTopLeft(find.text('Konten')).dy;
      expect(barOverlay(), findsNothing);

      await tester.pumpWidget(buildScenario(true, false));
      await tester.pump(const Duration(milliseconds: 16));
      expect(barOverlay(), findsOneWidget);
      expect(tester.getTopLeft(find.text('Konten')).dy, contentTop);
      final barRect = tester.getRect(
        find.descendant(
          of: find.byType(IgnorePointer),
          matching: find.byWidgetPredicate(
            (w) => w is SizedBox && w.height == 4,
          ),
        ),
      );
      expect(barRect.height, 4);
      expect(barRect.top, 24);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.pumpWidget(buildScenario(true, true));
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(IgnorePointer),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
      );
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('Muncul saat memuat di 5 layar, hilang saat selesai/gagal, tidak menghalangi ketukan',
        (tester) async {
      final profileGate = Completer<void>();
      final summaryGate = Completer<void>();
      final recentGate = Completer<void>();
      final listGate = Completer<void>();
      final statsGate = Completer<void>();
      final targetsGate = Completer<void>();
      api.getMeGate = profileGate;
      txApi.summaryGates.addAll([summaryGate, Completer<void>()..complete()]);
      txApi.listGates.add(
        GatedRequest(recentGate, where: (call) => call.limit == 5),
      );
      txApi.listGates.add(
        GatedRequest(listGate, where: (call) => call.limit == 20),
      );
      txApi.statisticsGate = statsGate;
      savingsApi.targetsGate = targetsGate;

      await signInAndPump(tester);
      expect(barOverlay(), findsOneWidget);
      final topBarTop = tester.getRect(find.byType(AppTopBar).first).top;

      // IgnorePointer: tombol Profil tetap bisa diketuk saat bar aktif.
      await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
      await settle(tester);
      expect(currentLocation(tester), '/profile');
      expect(barOverlay(), findsOneWidget);

      profileGate.complete();
      summaryGate.complete();
      recentGate.complete();
      await settle(tester);
      expect(barOverlay(), findsNothing);
      expect(tester.getRect(find.byType(AppTopBar).first).top, topBarTop);

      await tester.tap(find.text('Riwayat'));
      await settle(tester);
      expect(barOverlay(), findsOneWidget);
      listGate.complete();
      await settle(tester);
      expect(barOverlay(), findsNothing);

      await tester.tap(find.text('Statistik'));
      await settle(tester);
      expect(barOverlay(), findsOneWidget);
      statsGate.complete();
      await settle(tester);
      expect(barOverlay(), findsNothing);

      await tester.tap(find.text('Nabung'));
      await settle(tester);
      expect(barOverlay(), findsOneWidget);
      targetsGate.complete();
      await settle(tester);
      expect(barOverlay(), findsNothing);
    });

    testWidgets('Error saat memuat menghentikan bar', (tester) async {
      txApi.getSummaryErrorCode = '500';
      await signInAndPump(tester);
      await settle(tester);
      expect(barOverlay(), findsNothing);
    });
  });
}
