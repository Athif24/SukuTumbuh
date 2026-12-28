import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:sukutumbuh_mobile/features/transactions/models/transaction.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_button.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_text_field.dart';

import 'fakes.dart';
import 'widget_test.dart';

Finder field(String label) => find.descendant(
      of: find.byWidgetPredicate(
        (widget) => widget is AppTextField && widget.label == label,
      ),
      matching: find.byType(EditableText),
    ).last;

String location(WidgetTester tester) =>
    (tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig
            as GoRouter)
        .state
        .matchedLocation;

List<TransactionItem> seedItems(int count) => List.generate(count, (i) {
      final number = i + 1;
      return TransactionItem(
        id: 'tx-$number',
        type: number.isEven ? TransactionType.income : TransactionType.expense,
        amount: number * 1000,
        description: 'Item $number',
        date: '2026-12-25',
        createdAt: DateTime(2026, 12, 25, 0, 0, number),
      );
    });

void main() {
  late FakeAuthGateway auth;
  late FakeProfileApi api;
  late FakeTransactionsApi txApi;

  setUp(() {
    auth = FakeAuthGateway();
    api = FakeProfileApi(auth);
    txApi = FakeTransactionsApi(auth);
  });

  tearDown(() async {
    auth.dispose();
    await Future<void>.delayed(Duration.zero);
  });

  Future<void> openTab(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await settle(tester);
  }

  group('Catat', () {
    testWidgets('Validasi, cegah double submit, simpan lalu kembali Beranda',
        (tester) async {
      await auth.signInAs('uid-1', name: 'Andi');
      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await settle(tester);
      await openTab(tester, 'Catat');

      await tester.tap(find.widgetWithText(AppButton, 'Simpan pengeluaran'));
      await settle(tester);
      expect(find.text('Nominal wajib diisi'), findsOneWidget);
      expect(find.text('Keterangan wajib diisi'), findsOneWidget);

      await tester.enterText(field('Nominal (Rp)'), '1000000000000');
      expect(
        tester.widget<EditableText>(field('Nominal (Rp)')).controller.text,
        '1.000.000.000.000',
      );
      await tester.enterText(field('Keterangan'), 'Belanja besar');

      txApi.createGate = Completer<void>();
      // Tap ganda: guard _submitting mencegah enqueue kedua walau POST ditahan.
      await tester.tap(find.widgetWithText(AppButton, 'Simpan pengeluaran'));
      await tester.tap(find.widgetWithText(AppButton, 'Simpan pengeluaran'));
      await settle(tester);
      // Form selesai begitu tersimpan lokal; sync jalan di belakang.
      expect(location(tester), '/');
      expect(txApi.calls.where((c) => c == 'POST /transactions'), hasLength(1));

      txApi.createGate!.complete();
      await settle(tester);

      expect(location(tester), '/');
      await scrollUntilFound(tester, find.text('Belanja besar'));
      expect(find.text('Belanja besar'), findsOneWidget);
      expect(find.text('−Rp1.000.000.000.000'), findsWidgets);
      await scrollToTop(tester);
      expect(find.text('Saldo tersedia'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Form dikosongkan setelah simpan dan saat ganti akun',
        (tester) async {
      await auth.signInAs('uid-1', name: 'Andi');
      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await settle(tester);
      await openTab(tester, 'Catat');

      await tester.enterText(field('Nominal (Rp)'), '25000');
      await tester.enterText(field('Keterangan'), 'Makan siang');
      await tester.tap(find.widgetWithText(AppButton, 'Simpan pengeluaran'));
      await settle(tester);

      expect(location(tester), '/');
      await openTab(tester, 'Catat');
      expect(
        tester.widget<EditableText>(field('Nominal (Rp)')).controller.text,
        isEmpty,
      );
      expect(
        tester.widget<EditableText>(field('Keterangan')).controller.text,
        isEmpty,
      );

      await tester.enterText(field('Nominal (Rp)'), '99000');
      await tester.enterText(field('Keterangan'), 'Data akun lama');
      await auth.signInAs('uid-2', name: 'Budi');
      await settle(tester);

      if (location(tester) != '/catat') {
        await openTab(tester, 'Catat');
      }
      expect(
        tester.widget<EditableText>(field('Nominal (Rp)')).controller.text,
        isEmpty,
      );
      expect(
        tester.widget<EditableText>(field('Keterangan')).controller.text,
        isEmpty,
      );
    });

    testWidgets('Tidak overflow di layar kecil 320x568 dengan nominal 1 triliun',
        (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await auth.signInAs('uid-1', name: 'Andi');
      txApi.seed('uid-1', [
        TransactionItem(
          id: 'big-1',
          type: TransactionType.expense,
          amount: 1000000000000,
          description: 'Belanja triliunan',
          date: '2026-12-25',
          createdAt: DateTime(2026, 12, 25),
        ),
      ]);
      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await settle(tester);
      expect(tester.takeException(), isNull);
      await scrollUntilFound(tester, find.text('−Rp1.000.000.000.000'));
      expect(find.text('−Rp1.000.000.000.000'), findsWidgets);

      await openTab(tester, 'Catat');
      await tester.showKeyboard(field('Nominal (Rp)'));
      await tester.enterText(field('Nominal (Rp)'), '1000000000000');
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(
        tester.widget<EditableText>(field('Nominal (Rp)')).controller.text,
        '1.000.000.000.000',
      );
    });
  });

  group('Riwayat', () {
    testWidgets('Filter, pagination cursor, ubah dan hapus dengan konfirmasi',
        (tester) async {
      await auth.signInAs('uid-1', name: 'Andi');
      txApi.seed('uid-1', seedItems(25));
      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await settle(tester);
      await openTab(tester, 'Riwayat');

      expect(find.text('Item 25'), findsWidgets);
      expect(find.text('Item 1'), findsNothing);

      await tester.drag(find.byType(ListView), const Offset(0, -3000));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(find.text('Item 1'), findsWidgets);
      expect(
        txApi.calls.any((c) => c.contains('&cursor=')),
        isTrue,
      );

      await tester.tap(find.text('Masuk').last);
      await settle(tester);
      expect(find.text('Item 24'), findsWidgets);
      expect(find.text('Item 25'), findsNothing);

      await tester.tap(find.text('Semua').last);
      await settle(tester);

      // Ubah lewat layar terpisah
      await tester.tap(find.text('Item 25').first);
      await settle(tester);
      await tester.tap(find.text('Ubah'));
      await settle(tester);
      expect(location(tester), '/transactions/edit');
      await tester.enterText(field('Keterangan'), 'Item 25 ubah');
      await tester.tap(find.widgetWithText(AppButton, 'Simpan pengeluaran'));
      await settle(tester);
      expect(location(tester), '/riwayat');
      expect(find.text('Item 25 ubah'), findsWidgets);

      // Hapus butuh konfirmasi
      await tester.tap(find.text('Item 25 ubah').first);
      await settle(tester);
      await tester.tap(find.text('Hapus').first);
      await settle(tester);
      expect(find.text('Hapus catatan?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Hapus'));
      await settle(tester);
      expect(find.text('Item 25 ubah'), findsNothing);

      final beforeRefresh = txApi.calls
          .where((c) => c.startsWith('GET /transactions?type=all'))
          .length;
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(RefreshIndicator)),
      );
      for (var i = 0; i < 4; i++) {
        await gesture.moveBy(const Offset(0, 100));
        await tester.pump();
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        txApi.calls
            .where((c) => c.startsWith('GET /transactions?type=all'))
            .length,
        greaterThan(beforeRefresh),
      );
    });

    testWidgets('Ganti akun membersihkan riwayat akun lama', (tester) async {
      await auth.signInAs('uid-1', name: 'Andi');
      txApi.seed('uid-1', seedItems(3));
      await tester.pumpWidget(buildTestApp(auth, api, txApi));
      await settle(tester);
      await openTab(tester, 'Riwayat');
      expect(find.text('Item 1'), findsWidgets);

      await auth.signInAs('uid-2', name: 'Budi');
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('Item 1'), findsNothing);
      await settle(tester);
      await scrollUntilFound(tester, find.text('Belum ada catatan'));
      expect(find.text('Belum ada catatan'), findsOneWidget);
    });
  });
}
