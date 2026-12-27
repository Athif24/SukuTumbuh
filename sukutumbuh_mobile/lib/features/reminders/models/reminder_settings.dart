import 'package:flutter/material.dart';

class ReminderSettings {
  const ReminderSettings({
    this.incomeEnabled = true,
    this.incomeHour = 19,
    this.incomeMinute = 0,
    this.expenseEnabled = true,
    this.expenseHour = 20,
    this.expenseMinute = 0,
  });

  final bool incomeEnabled;
  final int incomeHour;
  final int incomeMinute;
  final bool expenseEnabled;
  final int expenseHour;
  final int expenseMinute;

  static const ReminderSettings defaults = ReminderSettings();

  TimeOfDay get incomeTime => TimeOfDay(hour: incomeHour, minute: incomeMinute);
  TimeOfDay get expenseTime =>
      TimeOfDay(hour: expenseHour, minute: expenseMinute);

  ReminderSettings copyWith({
    bool? incomeEnabled,
    int? incomeHour,
    int? incomeMinute,
    bool? expenseEnabled,
    int? expenseHour,
    int? expenseMinute,
  }) {
    return ReminderSettings(
      incomeEnabled: incomeEnabled ?? this.incomeEnabled,
      incomeHour: incomeHour ?? this.incomeHour,
      incomeMinute: incomeMinute ?? this.incomeMinute,
      expenseEnabled: expenseEnabled ?? this.expenseEnabled,
      expenseHour: expenseHour ?? this.expenseHour,
      expenseMinute: expenseMinute ?? this.expenseMinute,
    );
  }

  Map<String, dynamic> toJson() => {
        'incomeEnabled': incomeEnabled,
        'incomeHour': incomeHour,
        'incomeMinute': incomeMinute,
        'expenseEnabled': expenseEnabled,
        'expenseHour': expenseHour,
        'expenseMinute': expenseMinute,
      };

  static ReminderSettings fromJson(Map<String, dynamic> json) {
    int readInt(String key, int fallback, int max) {
      final value = json[key];
      if (value is! num) return fallback;
      final i = value.toInt();
      if (i < 0 || i > max) return fallback;
      return i;
    }

    bool readBool(String key, bool fallback) {
      final value = json[key];
      return value is bool ? value : fallback;
    }

    return ReminderSettings(
      incomeEnabled: readBool('incomeEnabled', true),
      incomeHour: readInt('incomeHour', 19, 23),
      incomeMinute: readInt('incomeMinute', 0, 59),
      expenseEnabled: readBool('expenseEnabled', true),
      expenseHour: readInt('expenseHour', 20, 23),
      expenseMinute: readInt('expenseMinute', 0, 59),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ReminderSettings &&
        other.incomeEnabled == incomeEnabled &&
        other.incomeHour == incomeHour &&
        other.incomeMinute == incomeMinute &&
        other.expenseEnabled == expenseEnabled &&
        other.expenseHour == expenseHour &&
        other.expenseMinute == expenseMinute;
  }

  @override
  int get hashCode => Object.hash(
        incomeEnabled,
        incomeHour,
        incomeMinute,
        expenseEnabled,
        expenseHour,
        expenseMinute,
      );
}

String formatReminderTime(int hour, int minute) {
  final h = hour.toString().padLeft(2, '0');
  final m = minute.toString().padLeft(2, '0');
  return '$h.$m';
}
