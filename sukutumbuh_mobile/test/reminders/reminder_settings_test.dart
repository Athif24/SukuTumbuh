import 'package:flutter_test/flutter_test.dart';
import 'package:sukutumbuh_mobile/features/reminders/data/flutter_reminder_notification_gateway.dart';
import 'package:sukutumbuh_mobile/features/reminders/data/reminder_notification_gateway.dart';
import 'package:sukutumbuh_mobile/features/reminders/data/reminder_repository.dart';
import 'package:sukutumbuh_mobile/features/reminders/models/reminder_settings.dart';
import 'package:timezone/timezone.dart' as tz;

import '../fakes.dart';

void main() {
  group('ReminderSettings', () {
    test('default aktif, pemasukan 19:00 dan pengeluaran 20:00', () {
      const settings = ReminderSettings.defaults;
      expect(settings.incomeEnabled, isTrue);
      expect(settings.incomeHour, 19);
      expect(settings.incomeMinute, 0);
      expect(settings.expenseEnabled, isTrue);
      expect(settings.expenseHour, 20);
      expect(settings.expenseMinute, 0);
      expect(formatReminderTime(settings.incomeHour, settings.incomeMinute),
          '19.00');
      expect(formatReminderTime(settings.expenseHour, settings.expenseMinute),
          '20.00');
    });

    test('fromJson menolak nilai di luar rentang dan tipe salah', () {
      final settings = ReminderSettings.fromJson(const <String, dynamic>{
        'incomeEnabled': 'true',
        'incomeHour': 99,
        'incomeMinute': -1,
        'expenseEnabled': false,
        'expenseHour': 7,
        'expenseMinute': 15,
      });
      expect(settings.incomeEnabled, isTrue);
      expect(settings.incomeHour, 19);
      expect(settings.incomeMinute, 0);
      expect(settings.expenseEnabled, isFalse);
      expect(settings.expenseHour, 7);
      expect(settings.expenseMinute, 15);
    });
  });

  group('nextInstanceFor', () {
    test('jam hari ini sudah lewat -> jadwalkan besok', () {
      final now = tz.TZDateTime.utc(2026, 12, 27, 19, 30);
      final next = FlutterReminderNotificationGateway.nextInstanceFor(
          now, 19, 0);
      expect(next, tz.TZDateTime.utc(2026, 12, 28, 19, 0));
    });

    test('jam sama persis -> besok, belum lewat -> hari ini', () {
      final exact = tz.TZDateTime.utc(2026, 12, 27, 19, 0);
      expect(FlutterReminderNotificationGateway.nextInstanceFor(exact, 19, 0),
          tz.TZDateTime.utc(2026, 12, 28, 19, 0));

      final before = tz.TZDateTime.utc(2026, 12, 27, 18, 59);
      expect(FlutterReminderNotificationGateway.nextInstanceFor(before, 19, 0),
          tz.TZDateTime.utc(2026, 12, 27, 19, 0));
    });
  });

  group('ReminderRepository', () {
    late FakeOfflineStore store;
    late FakeReminderNotificationGateway gateway;
    late ReminderRepository repo;

    setUp(() {
      store = FakeOfflineStore();
      gateway = FakeReminderNotificationGateway();
      repo = ReminderRepository(store, gateway);
    });

    test('flag izin sudah pernah diminta bersifat per device, bukan per akun',
        () async {
      expect(await repo.hasPromptedPermission(), isFalse);
      await repo.saveSettings('uid-1',
          const ReminderSettings(incomeHour: 8, expenseHour: 21));
      await repo.requestPermission();

      expect(await repo.hasPromptedPermission(), isTrue);
      expect(
        await store.readCache('uid-1', ReminderRepository.settingsCacheKey),
        isNotNull,
      );

      await store.clearAccount('uid-1');
      expect(await repo.hasPromptedPermission(), isTrue);
      expect(await repo.loadSettings('uid-1'), ReminderSettings.defaults);
    });

    test('maksimal 2 jadwal ID tetap dengan judul & isi sesuai spesifikasi',
        () async {
      await repo.applyForUser(uid: 'uid-1');

      expect(gateway.scheduled, hasLength(2));
      final income = gateway.scheduled
          .firstWhere((e) => e.id == kIncomeReminderId);
      final expense = gateway.scheduled
          .firstWhere((e) => e.id == kExpenseReminderId);
      expect(income.title, 'SukuTumbuh');
      expect(income.body, 'Jangan lupa catat pemasukan hari ini.');
      expect(income.hour, 19);
      expect(income.minute, 0);
      expect(income.payload, kReminderPayloadHome);
      expect(expense.title, 'SukuTumbuh');
      expect(expense.body, 'Jangan lupa catat pengeluaran hari ini.');
      expect(expense.hour, 20);
      expect(expense.minute, 0);
      expect(expense.payload, kReminderPayloadHome);
    });

    test('izin ditolak -> tidak ada jadwal; preferensi tetap tersimpan',
        () async {
      await repo.saveSettings('uid-1',
          const ReminderSettings(incomeEnabled: false, expenseHour: 22));
      await repo.applyForUser(
        uid: 'uid-1',
        permissionStatus: ReminderPermissionStatus.denied,
      );
      expect(gateway.scheduled, isEmpty);
      expect(await repo.loadSettings('uid-1'),
          const ReminderSettings(incomeEnabled: false, expenseHour: 22));

      await repo.applyForUser(
        uid: 'uid-1',
        permissionStatus: ReminderPermissionStatus.granted,
      );
      expect(gateway.scheduled, hasLength(1));
      expect(gateway.scheduled.single.id, kExpenseReminderId);
      expect(gateway.scheduled.single.hour, 22);
    });
  });
}
