enum ReminderPermissionStatus {
  granted,
  denied,
  permanentlyDenied,
}

extension ReminderPermissionStatusX on ReminderPermissionStatus {
  bool get isGranted => this == ReminderPermissionStatus.granted;

  bool get canRequestSystemDialog =>
      this == ReminderPermissionStatus.denied;
}

class ReminderTapEvent {
  const ReminderTapEvent(this.payload);

  final String? payload;
}

class DailyReminderRequest {
  const DailyReminderRequest({
    required this.id,
    required this.title,
    required this.body,
    required this.hour,
    required this.minute,
    required this.payload,
  });

  final int id;
  final String title;
  final String body;
  final int hour;
  final int minute;
  final String payload;
}

abstract class ReminderNotificationGateway {
  Future<void> initialize({
    required void Function(ReminderTapEvent event) onTap,
  });

  Future<ReminderPermissionStatus> getPermissionStatus();

  Future<ReminderPermissionStatus> requestPermission();

  Future<void> scheduleDaily(DailyReminderRequest request);

  Future<void> cancel(int id);

  Future<void> cancelAll();

  Future<String?> getLaunchPayload();
}
