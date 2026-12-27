import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/core/offline/offline_providers.dart';
import 'package:sukutumbuh_mobile/features/auth/providers/auth_providers.dart';
import 'package:sukutumbuh_mobile/features/reminders/data/flutter_reminder_notification_gateway.dart';
import 'package:sukutumbuh_mobile/features/reminders/data/reminder_notification_gateway.dart';
import 'package:sukutumbuh_mobile/features/reminders/data/reminder_repository.dart';
import 'package:sukutumbuh_mobile/features/reminders/providers/reminder_providers.dart';

import '../fakes.dart';

Future<void> flush() => Future<void>.delayed(const Duration(milliseconds: 20));

ProviderContainer makeContainer(
  FakeAuthGateway auth,
  FakeOfflineStore store,
  FakeReminderNotificationGateway gateway,
) {
  return ProviderContainer(
    overrides: [
      authGatewayProvider.overrideWithValue(auth),
      offlineStoreProvider.overrideWithValue(store),
      reminderNotificationGatewayProvider.overrideWithValue(gateway),
    ],
  );
}

void main() {
  late FakeAuthGateway auth;
  late FakeOfflineStore store;
  late FakeReminderNotificationGateway gateway;
  late ProviderContainer container;

  setUp(() {
    auth = FakeAuthGateway();
    store = FakeOfflineStore();
    gateway = FakeReminderNotificationGateway();
    container = makeContainer(auth, store, gateway);
  });

  tearDown(() async {
    container.dispose();
    auth.dispose();
    await flush();
  });

  ReminderController reminder() =>
      container.read(reminderControllerProvider.notifier);

  test('izin disetujui saat pertama masuk Beranda -> 2 jadwal default',
      () async {
    await auth.signInAs('uid-1', name: 'Andi');
    await flush();

    await reminder().maybePromptPermissionOnFirstHomeEntry();

    expect(gateway.calls.where((c) => c == 'requestPermission'), hasLength(1));
    expect(gateway.scheduled, hasLength(2));
    expect(gateway.scheduled.map((e) => e.id), containsAll([
          kIncomeReminderId,
          kExpenseReminderId,
        ]));
    final income =
        gateway.scheduled.firstWhere((e) => e.id == kIncomeReminderId);
    final expense =
        gateway.scheduled.firstWhere((e) => e.id == kExpenseReminderId);
    expect('${income.hour}:${income.minute}', '19:0');
    expect('${expense.hour}:${expense.minute}', '20:0');
    expect(container.read(reminderControllerProvider).permissionGranted, isTrue);
  });

  test('izin ditolak -> checkbox tidak aktif & tanpa jadwal; flag per device',
      () async {
    gateway = FakeReminderNotificationGateway(
      initialStatus: ReminderPermissionStatus.denied,
      nextRequestStatus: ReminderPermissionStatus.denied,
    );
    container.dispose();
    container = makeContainer(auth, store, gateway);

    await auth.signInAs('uid-1', name: 'Andi');
    await flush();
    await reminder().maybePromptPermissionOnFirstHomeEntry();

    expect(gateway.calls.where((c) => c == 'requestPermission'), hasLength(1));
    expect(gateway.scheduled, isEmpty);
    expect(container.read(reminderControllerProvider).permissionGranted, isFalse);
    expect(await store.readCache('__device__', 'reminder_permission_prompted'),
        '1');

    // Ganti akun: tidak boleh meminta dialog lagi (flag per device).
    await auth.signInAs('uid-2', name: 'Budi');
    await flush();
    await reminder().maybePromptPermissionOnFirstHomeEntry();
    expect(gateway.calls.where((c) => c == 'requestPermission'), hasLength(1));
    expect(gateway.scheduled, isEmpty);
  });

  test('izin diberikan belakangan -> aktif sesuai preferensi tersimpan',
      () async {
    gateway = FakeReminderNotificationGateway(
      initialStatus: ReminderPermissionStatus.denied,
      nextRequestStatus: ReminderPermissionStatus.denied,
    );
    container.dispose();
    container = makeContainer(auth, store, gateway);

    await auth.signInAs('uid-1', name: 'Andi');
    await flush();
    await reminder().maybePromptPermissionOnFirstHomeEntry();
    expect(gateway.scheduled, isEmpty);

    // User mematikan pengeluaran saat izin masih ditolak; checkbox tap
    // memicu dialog sistem namun tetap ditolak.
    await reminder().setExpenseEnabled(false);
    expect(gateway.scheduled, isEmpty);

    // User mengizinkan lewat Settings HP; saat app reopen/resume cek ulang.
    gateway.permissionStatus = ReminderPermissionStatus.granted;
    await reminder().refreshPermissionStatus();

    expect(gateway.scheduled, hasLength(1));
    expect(gateway.scheduled.single.id, kIncomeReminderId);
    expect(container.read(reminderControllerProvider).permissionGranted, isTrue);
  });

  test('ubah jam & matikan toggle memperbarui jadwal dan cache akun',
      () async {
    await auth.signInAs('uid-1', name: 'Andi');
    await flush();
    await reminder().maybePromptPermissionOnFirstHomeEntry();

    await reminder().setIncomeTime(const TimeOfDay(hour: 7, minute: 15));
    await reminder().setExpenseTime(const TimeOfDay(hour: 21, minute: 45));

    expect(
      gateway.scheduled.firstWhere((e) => e.id == kIncomeReminderId).hour,
      7,
    );
    expect(
      gateway.scheduled.firstWhere((e) => e.id == kIncomeReminderId).minute,
      15,
    );
    expect(
      gateway.scheduled.firstWhere((e) => e.id == kExpenseReminderId).hour,
      21,
    );
    expect(
      gateway.scheduled.firstWhere((e) => e.id == kExpenseReminderId).minute,
      45,
    );

    final cached = await store.readCache(
      'uid-1',
      ReminderRepository.settingsCacheKey,
    );
    expect(cached, contains('"incomeHour":7'));
    expect(cached, contains('"expenseMinute":45'));

    await reminder().setIncomeEnabled(false);
    expect(gateway.scheduled, hasLength(1));
    expect(gateway.scheduled.single.id, kExpenseReminderId);

    await reminder().setExpenseEnabled(false);
    expect(gateway.scheduled, isEmpty);
  });

  test('logout membatalkan jadwal tanpa menghapus setting & flag device',
      () async {
    await auth.signInAs('uid-1', name: 'Andi');
    await flush();
    await reminder().maybePromptPermissionOnFirstHomeEntry();
    await reminder().setIncomeTime(const TimeOfDay(hour: 6, minute: 30));
    expect(gateway.scheduled, hasLength(2));

    await auth.signOut();
    await flush();

    expect(gateway.scheduled, isEmpty);
    expect(
      await store.readCache('uid-1', ReminderRepository.settingsCacheKey),
      contains('"incomeHour":6'),
    );
    expect(
      await store.readCache('__device__', 'reminder_permission_prompted'),
      '1',
    );
  });

  test('ganti akun: batalkan jadwal lama, terapkan setting akun baru',
      () async {
    await auth.signInAs('uid-1', name: 'Andi');
    await flush();
    await reminder().maybePromptPermissionOnFirstHomeEntry();
    await reminder().setIncomeTime(const TimeOfDay(hour: 6, minute: 30));
    await reminder().setExpenseEnabled(false);

    await auth.signInAs('uid-2', name: 'Budi');
    await flush();

    expect(gateway.scheduled, hasLength(2));
    expect(gateway.scheduled.map((e) => e.id), containsAll([
          kIncomeReminderId,
          kExpenseReminderId,
        ]));
    final income =
        gateway.scheduled.firstWhere((e) => e.id == kIncomeReminderId);
    expect(income.hour, 19);

    // Kembali ke uid-1 -> setting akun lama dipulihkan.
    await auth.signInAs('uid-1', name: 'Andi');
    await flush();
    expect(gateway.scheduled, hasLength(1));
    expect(gateway.scheduled.single.id, kIncomeReminderId);
    expect(gateway.scheduled.single.hour, 6);
    expect(gateway.scheduled.single.minute, 30);
  });

  test('hapus akun: batalkan jadwal, hapus setting akun, flag device tetap',
      () async {
    await auth.signInAs('uid-1', name: 'Andi');
    await flush();
    await reminder().maybePromptPermissionOnFirstHomeEntry();

    // Mengikuti urutan AuthRepository.deleteAccount: cache akun dibersihkan
    // setelah Firebase delete, lalu stream auth memancarkan null.
    await store.clearAccount('uid-1');
    await auth.currentFakeUser!.delete();
    await flush();

    expect(gateway.scheduled, isEmpty);
    expect(
      await store.readCache('uid-1', ReminderRepository.settingsCacheKey),
      isNull,
    );
    expect(
      await store.readCache('__device__', 'reminder_permission_prompted'),
      '1',
    );
  });

  test('tap notifikasi (launch payload/fg callback) diteruskan', () async {
    gateway.launchPayload = kReminderPayloadHome;
    await auth.signInAs('uid-1', name: 'Andi');
    await flush();
    await reminder().ensureInitialized();

    expect(await reminder().getLaunchPayload(), kReminderPayloadHome);
    expect(gateway.onTap, isNotNull);
  });

  test('resume tanpa perubahan tidak memanggil cancel/schedule', () async {
    await auth.signInAs('uid-1', name: 'Andi');
    await flush();
    await reminder().maybePromptPermissionOnFirstHomeEntry();
    final before = List<String>.from(gateway.calls);

    await reminder().refreshPermissionStatus();

    final added = gateway.calls.skip(before.length);
    expect(
      added.where(
        (c) => c.startsWith('cancel') || c.startsWith('scheduleDaily'),
      ),
      isEmpty,
    );

    // Saat izin dicabut, hanya ID terkait yang dibatalkan (tanpa cancelAll).
    gateway.permissionStatus = ReminderPermissionStatus.denied;
    final beforeRevoke = List<String>.from(gateway.calls);
    await reminder().refreshPermissionStatus();

    final revoked = gateway.calls.skip(beforeRevoke.length).toList();
    expect(revoked, containsAll(['cancel:$kIncomeReminderId', 'cancel:$kExpenseReminderId']));
    expect(revoked, isNot(contains('cancelAll')));
    expect(gateway.scheduled, isEmpty);
  });

  test('matikan satu toggle hanya membatalkan ID terkait tanpa cancelAll',
      () async {
    await auth.signInAs('uid-1', name: 'Andi');
    await flush();
    await reminder().maybePromptPermissionOnFirstHomeEntry();
    final before = List<String>.from(gateway.calls);

    await reminder().setIncomeEnabled(false);

    final added = gateway.calls.skip(before.length).toList();
    expect(added, contains('cancel:$kIncomeReminderId'));
    expect(added, isNot(contains('cancelAll')));
    expect(gateway.scheduled.map((e) => e.id), [kExpenseReminderId]);
  });

  test('buka aplikasi tanpa login membatalkan jadwal lama', () async {
    gateway.scheduled.add(
      const DailyReminderRequest(
        id: kIncomeReminderId,
        title: 'SukuTumbuh',
        body: 'Jangan lupa catat pemasukan hari ini.',
        hour: 19,
        minute: 0,
        payload: kReminderPayloadHome,
      ),
    );

    reminder(); // picu langganan authStateChanges (event pertama null)
    await flush();

    expect(gateway.calls, contains('cancelAll'));
    expect(gateway.calls.where((c) => c.startsWith('scheduleDaily')), isEmpty);
    expect(gateway.scheduled, isEmpty);
  });

  test('auth, Home, resume, dan Profil berurutan dalam satu antrean', () async {
    await auth.signInAs('uid-1', name: 'Andi');
    await flush();
    await reminder().maybePromptPermissionOnFirstHomeEntry();
    await reminder().setIncomeTime(const TimeOfDay(hour: 6, minute: 30));

    final resume = reminder().refreshPermissionStatus();
    final profile = reminder().loadForCurrentUser();
    await auth.signInAs('uid-2', name: 'Budi');
    final home = reminder().maybePromptPermissionOnFirstHomeEntry();
    await Future.wait([resume, profile, home]);
    await flush();

    expect(gateway.calls.where((c) => c == 'cancelAll'), hasLength(1));
    expect(gateway.scheduled, hasLength(2));
    final income = gateway.scheduled
        .firstWhere((e) => e.id == kIncomeReminderId);
    expect('${income.hour}:${income.minute}', '19:0');
  });
}
