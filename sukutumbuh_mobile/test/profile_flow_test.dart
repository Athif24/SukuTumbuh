
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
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

  testWidgets('nama tampil di Profil bila profil sudah dimuat', (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(buildTestApp(auth, api, txApi));
    await settle(tester);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
    await settle(tester);

    expect(location(tester), '/profile');
    expect(find.text('Andi'), findsOneWidget);
  });

  testWidgets('Profil tanpa icon back; system back kembali ke Beranda',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(buildTestApp(auth, api, txApi));
    await settle(tester);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
    await tester.pumpAndSettle();
    expect(location(tester), '/profile');
    expect(find.byTooltip('Kembali'), findsNothing);

    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(location(tester), '/');

    // Beranda -> Profil -> tab lain -> Beranda
    await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
    await tester.pumpAndSettle();
    expect(location(tester), '/profile');
    await tester.tap(find.text('Riwayat'));
    await tester.pumpAndSettle();
    expect(location(tester), '/riwayat');
    await tester.tap(find.text('Beranda'));
    await tester.pumpAndSettle();
    expect(location(tester), '/');
  });

  testWidgets('ubah nama gagal: nama lama tetap tampil dan pesan gagal muncul',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(buildTestApp(auth, api, txApi));
    await settle(tester);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Profil'));
    await settle(tester);
    expect(find.text('Andi'), findsOneWidget);

    api.patchNameErrorCode = '500';
    await tester.tap(find.widgetWithText(OutlinedButton, 'Ubah nama'));
    await settle(tester);
    await tester.enterText(field('Nama'), 'Andi Baru');
    await tester.tap(find.widgetWithText(AppButton, 'Simpan'));
    await settle(tester);

    // Dialog tetap terbuka menampilkan error; nama lama tetap di layar profil.
    expect(find.text('Gagal menghubungi server. Coba lagi nanti'), findsOneWidget);
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(find.text('Andi'), findsOneWidget);
    expect(find.text('Andi Baru'), findsNothing);
  });
}
