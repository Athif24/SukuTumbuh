import 'dart:convert';

import '../../../core/offline/offline_store.dart';
import '../models/reminder_settings.dart';
import 'flutter_reminder_notification_gateway.dart';
import 'reminder_notification_gateway.dart';

class ReminderRepository {
  ReminderRepository(this._store, this._gateway);

  final OfflineStore _store;
  final ReminderNotificationGateway _gateway;

  static const String settingsCacheKey = 'reminder_settings';
  static const String permissionPromptedCacheKey =
      'reminder_permission_prompted';
  static const String _deviceScopeUid = '__device__';

  static const String incomeTitle = 'SukuTumbuh';
  static const String expenseTitle = 'SukuTumbuh';
  static const String incomeBody = 'Jangan lupa catat pemasukan hari ini.';
  static const String expenseBody = 'Jangan lupa catat pengeluaran hari ini.';

  Future<ReminderSettings> loadSettings(String uid) async {
    final raw = await _store.readCache(uid, settingsCacheKey);
    if (raw == null) return ReminderSettings.defaults;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return ReminderSettings.defaults;
      return ReminderSettings.fromJson(decoded);
    } catch (_) {
      return ReminderSettings.defaults;
    }
  }

  Future<void> saveSettings(String uid, ReminderSettings settings) async {
    await _store.saveCache(uid, settingsCacheKey, jsonEncode(settings.toJson()));
  }

  Future<void> deleteSettings(String uid) async {
    await _store.deleteCache(uid, settingsCacheKey);
  }

  Future<bool> hasPromptedPermission() async {
    final raw =
        await _store.readCache(_deviceScopeUid, permissionPromptedCacheKey);
    return raw == '1';
  }

  Future<void> markPermissionPrompted() async {
    await _store.saveCache(_deviceScopeUid, permissionPromptedCacheKey, '1');
  }

  Future<ReminderPermissionStatus> getPermissionStatus() {
    return _gateway.getPermissionStatus();
  }

  Future<ReminderPermissionStatus> requestPermission() async {
    final status = await _gateway.requestPermission();
    await markPermissionPrompted();
    return status;
  }

  Future<void> cancelAllSchedules() => _gateway.cancelAll();

  Future<void> applyForUser({
    required String uid,
    ReminderSettings? settings,
    ReminderPermissionStatus? permissionStatus,
  }) async {
    final resolvedSettings = settings ?? await loadSettings(uid);
    final resolvedPermission =
        permissionStatus ?? await _gateway.getPermissionStatus();

    // Jangan cancelAll di sini: hanya batalkan ID yang tidak aktif, dan
    // jadwalkan ID aktif (ID sama otomatis menimpa jadwal lama).
    // cancelAll dipakai hanya untuk logout/hapus/ganti akun.
    if (resolvedPermission.isGranted && resolvedSettings.incomeEnabled) {
      await _gateway.scheduleDaily(
        DailyReminderRequest(
          id: kIncomeReminderId,
          title: incomeTitle,
          body: incomeBody,
          hour: resolvedSettings.incomeHour,
          minute: resolvedSettings.incomeMinute,
          payload: kReminderPayloadHome,
        ),
      );
    } else {
      await _gateway.cancel(kIncomeReminderId);
    }

    if (resolvedPermission.isGranted && resolvedSettings.expenseEnabled) {
      await _gateway.scheduleDaily(
        DailyReminderRequest(
          id: kExpenseReminderId,
          title: expenseTitle,
          body: expenseBody,
          hour: resolvedSettings.expenseHour,
          minute: resolvedSettings.expenseMinute,
          payload: kReminderPayloadHome,
        ),
      );
    } else {
      await _gateway.cancel(kExpenseReminderId);
    }
  }
}
