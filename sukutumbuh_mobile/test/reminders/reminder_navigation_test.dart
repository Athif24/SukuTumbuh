import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:sukutumbuh_mobile/features/reminders/data/flutter_reminder_notification_gateway.dart';
import 'package:sukutumbuh_mobile/features/reminders/data/reminder_notification_gateway.dart';
import 'package:sukutumbuh_mobile/features/reminders/data/reminder_repository.dart';
import 'package:sukutumbuh_mobile/features/reminders/providers/reminder_providers.dart';
import 'package:sukutumbuh_mobile/shared/widgets/app_button.dart';

import '../fakes.dart';
import '../widget_test.dart';

String location(WidgetTester tester) =>
    (tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig
            as GoRouter)
        .state
        .matchedLocation;

ReminderController controllerOf(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(MaterialApp)))
        .read(reminderControllerProvider.notifier);

void main() {
  late FakeAuthGateway auth;
  late FakeProfileApi api;
  late FakeOfflineStore store;
  late FakeReminderNotificationGateway gateway;

  setUp(() {
    auth = FakeAuthGateway();
    api = FakeProfileApi(auth);
    store = FakeOfflineStore();
    gateway = FakeReminderNotificationGateway();
  });

  tearDown(() async {
    auth.dispose();
    await Future<void>.delayed(Duration.zero);
  });

  testWidgets('Profil menampilkan section Pengingat harian & status izin',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(
      buildTestApp(auth, api, null, store, null, null, gateway),
    );
    await settle(tester);

    await tester.tap(find.byTooltip('Profil'));
    await settle(tester);

    expect(find.text('Pengingat harian'), findsOneWidget);
    expect(find.text('19.00'), findsOneWidget);
    expect(find.text('20.00'), findsOneWidget);
    expect(find.text('Notifikasi belum diizinkan'), findsNothing);
    expect(
      find.byType(Checkbox).evaluate().every(
            (e) => (e.widget as Checkbox).value == true,
          ),
      isTrue,
    );

    // Simulasikan izin ditolak saat app dibuka kembali (check ulang izin).
    gateway.permissionStatus = ReminderPermissionStatus.denied;
    await controllerOf(tester).refreshPermissionStatus();
    await settle(tester);

    expect(find.text('Notifikasi belum diizinkan'), findsOneWidget);
    expect(find.widgetWithText(AppButton, 'Izinkan'), findsOneWidget);
    expect(
      find.byType(Checkbox).evaluate().every(
            (e) => (e.widget as Checkbox).value == false,
          ),
      isTrue,
    );
  });

  testWidgets('Ketuk notifikasi saat app buka di tab lain -> Beranda',
      (tester) async {
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(
      buildTestApp(auth, api, null, store, null, null, gateway),
    );
    await settle(tester);

    await tester.tap(find.text('Riwayat'));
    await settle(tester);
    expect(location(tester), '/riwayat');

    expect(gateway.onTap, isNotNull);
    gateway.onTap!(const ReminderTapEvent(kReminderPayloadHome));
    await settle(tester);

    expect(location(tester), '/');
    expect(find.text('Saldo tersedia'), findsOneWidget);
  });

  testWidgets('Cold start dari ketukan notifikasi -> Beranda', (tester) async {
    gateway.launchPayload = kReminderPayloadHome;
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(
      buildTestApp(auth, api, null, store, null, null, gateway),
    );
    await settle(tester);

    expect(location(tester), '/');
    expect(find.text('Saldo tersedia'), findsOneWidget);
  });

  testWidgets('Hapus akun lewat UI: jadwal batal, setting akun hilang, flag device tetap',
      (tester) async {
    await store.saveCache(
      '__device__',
      ReminderRepository.permissionPromptedCacheKey,
      '1',
    );
    await auth.signInAs('uid-1', name: 'Andi');
    await tester.pumpWidget(
      buildTestApp(auth, api, null, store, null, null, gateway),
    );
    await settle(tester);
    await controllerOf(tester).maybePromptPermissionOnFirstHomeEntry();
    await settle(tester);
    expect(gateway.scheduled, hasLength(2));

    await tester.tap(find.byTooltip('Profil'));
    await settle(tester);
    await tester.ensureVisible(find.widgetWithText(AppButton, 'Hapus Akun'));
    await tester.pump();
    await tester.tap(find.widgetWithText(AppButton, 'Hapus Akun'));
    await settle(tester);
    await tester.enterText(find.byType(TextFormField).last, 'rahasia123');
    await tester.tap(find.widgetWithText(AppButton, 'Hapus Akun').last);
    await settle(tester);

    expect(location(tester), '/login');
    expect(gateway.scheduled, isEmpty);
    expect(
      await store.readCache('uid-1', ReminderRepository.settingsCacheKey),
      isNull,
    );
    expect(
      await store.readCache(
        '__device__',
        ReminderRepository.permissionPromptedCacheKey,
      ),
      '1',
    );
  });
}
