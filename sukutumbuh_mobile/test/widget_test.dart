import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:sukutumbuh_mobile/features/auth/providers/auth_providers.dart';
import 'package:sukutumbuh_mobile/main.dart';

import 'fakes.dart';

Widget buildTestApp(FakeAuthGateway auth, FakeProfileApi api) {
  return ProviderScope(
    overrides: [
      authGatewayProvider.overrideWithValue(auth),
      profileApiProvider.overrideWithValue(api),
    ],
    child: const SukuTumbuhApp(),
  );
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  late FakeAuthGateway auth;
  late FakeProfileApi api;

  setUp(() {
    auth = FakeAuthGateway();
    api = FakeProfileApi(auth);
  });

  tearDown(() => auth.dispose());

  testWidgets('Belum login diarahkan ke layar Masuk', (tester) async {
    await tester.pumpWidget(buildTestApp(auth, api));
    await settle(tester);

    expect(find.text('Masuk'), findsWidgets);
    expect(find.text('Lupa sandi?'), findsOneWidget);
    expect(find.text('Belum punya akun? Daftar'), findsOneWidget);
  });

  testWidgets('Beranda menampilkan sapaan dari GET /me',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(buildTestApp(auth, api));
    await settle(tester);

    expect(find.text('Halo, Andi!'), findsOneWidget);
    expect(api.calls, contains('GET /me'));
  });

  testWidgets('Fallback sapaan Pengguna bila nama kosong', (tester) async {
    await auth.signInAs('uid-1', name: null);
    await tester.pumpWidget(buildTestApp(auth, api));
    await settle(tester);

    expect(find.text('Halo, Pengguna!'), findsOneWidget);
  });

  testWidgets('Router mengarahkan ke /login saat belum login',
      (tester) async {
    await tester.pumpWidget(buildTestApp(auth, api));
    await settle(tester);

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect((app.routerConfig as GoRouter).state.matchedLocation, '/login');
  });
}
