import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import 'reminder_notification_gateway.dart';

const int kIncomeReminderId = 1001;
const int kExpenseReminderId = 1002;
const String kReminderPayloadHome = 'reminder:home';

const String kReminderChannelId = 'daily_reminder';
const String kReminderChannelName = 'Pengingat harian';
const String kReminderChannelDescription =
    'Pengingat harian untuk mencatat pemasukan dan pengeluaran';

const AndroidNotificationChannel kReminderAndroidChannel =
    AndroidNotificationChannel(
  kReminderChannelId,
  kReminderChannelName,
  description: kReminderChannelDescription,
  importance: Importance.defaultImportance,
);

@pragma('vm:entry-point')
void reminderNotificationBackgroundTap(NotificationResponse response) {
  // Tidak ada navigasi di background isolate; payload dibaca saat app dibuka.
}

class FlutterReminderNotificationGateway implements ReminderNotificationGateway {
  FlutterReminderNotificationGateway(this._plugin);

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialized = false;
  bool _tzInitialized = false;

  static const AndroidInitializationSettings _androidInit =
      AndroidInitializationSettings('@drawable/ic_notification');

  @override
  Future<void> initialize({
    required void Function(ReminderTapEvent event) onTap,
  }) async {
    if (_initialized) return;
    await _ensureTimezone();

    const initSettings = InitializationSettings(android: _androidInit);
    await _plugin.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: (response) {
        onTap(ReminderTapEvent(response.payload));
      },
      onDidReceiveBackgroundNotificationResponse:
          reminderNotificationBackgroundTap,
    );

    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await android?.createNotificationChannel(kReminderAndroidChannel);

    _initialized = true;
  }

  Future<void> _ensureTimezone() async {
    if (_tzInitialized) return;
    tz.initializeTimeZones();
    try {
      final local = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(local.identifier));
    } catch (e) {
      debugPrint('Reminder timezone fallback to UTC: $e');
      tz.setLocalLocation(tz.getLocation('UTC'));
    }
    _tzInitialized = true;
  }

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();

  @override
  Future<ReminderPermissionStatus> getPermissionStatus() async {
    final android = _android;
    if (android == null) return ReminderPermissionStatus.granted;
    final enabled = await android.areNotificationsEnabled() ?? false;
    if (enabled) return ReminderPermissionStatus.granted;
    // Plugin API tidak membedakan denied vs permanently denied secara langsung.
    // Arahkan ke denied; alur UI tetap memberi tombol izin/petunjuk pengaturan.
    return ReminderPermissionStatus.denied;
  }

  @override
  Future<ReminderPermissionStatus> requestPermission() async {
    final android = _android;
    if (android == null) return ReminderPermissionStatus.granted;
    final granted = await android.requestNotificationsPermission() ?? false;
    if (granted) return ReminderPermissionStatus.granted;
    return ReminderPermissionStatus.denied;
  }

  @override
  Future<void> scheduleDaily(DailyReminderRequest request) async {
    await _ensureTimezone();
    final scheduled = _nextInstance(request.hour, request.minute);
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        kReminderChannelId,
        kReminderChannelName,
        channelDescription: kReminderChannelDescription,
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      ),
    );

    await _plugin.zonedSchedule(
      id: request.id,
      title: request.title,
      body: request.body,
      scheduledDate: scheduled,
      notificationDetails: details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: DateTimeComponents.time,
      payload: request.payload,
    );
  }

  @visibleForTesting
  static tz.TZDateTime nextInstanceFor(
    tz.TZDateTime now,
    int hour,
    int minute,
  ) {
    var scheduled = tz.TZDateTime(
      now.location,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );
    if (!scheduled.isAfter(now)) {
      scheduled = scheduled.add(const Duration(days: 1));
    }
    return scheduled;
  }

  tz.TZDateTime _nextInstance(int hour, int minute) {
    return nextInstanceFor(tz.TZDateTime.now(tz.local), hour, minute);
  }

  @override
  Future<void> cancel(int id) => _plugin.cancel(id: id);

  @override
  Future<void> cancelAll() => _plugin.cancelAll();

  @override
  Future<String?> getLaunchPayload() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details == null || !details.didNotificationLaunchApp) return null;
    return details.notificationResponse?.payload;
  }
}
