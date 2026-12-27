import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/offline/offline_providers.dart';
import '../../auth/providers/auth_providers.dart';
import '../data/flutter_reminder_notification_gateway.dart';
import '../data/reminder_notification_gateway.dart';
import '../data/reminder_repository.dart';
import '../models/reminder_settings.dart';

final flutterLocalNotificationsPluginProvider =
    Provider<FlutterLocalNotificationsPlugin>((ref) {
  return FlutterLocalNotificationsPlugin();
});

final reminderNotificationGatewayProvider =
    Provider<ReminderNotificationGateway>((ref) {
  return FlutterReminderNotificationGateway(
    ref.watch(flutterLocalNotificationsPluginProvider),
  );
});

final reminderRepositoryProvider = Provider<ReminderRepository>((ref) {
  return ReminderRepository(
    ref.watch(offlineStoreProvider),
    ref.watch(reminderNotificationGatewayProvider),
  );
});

class ReminderUiState {
  const ReminderUiState({
    this.settings = ReminderSettings.defaults,
    this.permissionStatus = ReminderPermissionStatus.denied,
    this.loadedUid,
    this.loading = false,
    this.promptChecked = false,
    this.devicePrompted = false,
  });

  final ReminderSettings settings;
  final ReminderPermissionStatus permissionStatus;
  final String? loadedUid;
  final bool loading;
  final bool promptChecked;
  final bool devicePrompted;

  bool get permissionGranted => permissionStatus.isGranted;

  ReminderUiState copyWith({
    ReminderSettings? settings,
    ReminderPermissionStatus? permissionStatus,
    Object? loadedUid = _sentinel,
    bool? loading,
    bool? promptChecked,
    bool? devicePrompted,
  }) {
    return ReminderUiState(
      settings: settings ?? this.settings,
      permissionStatus: permissionStatus ?? this.permissionStatus,
      loadedUid: identical(loadedUid, _sentinel)
          ? this.loadedUid
          : loadedUid as String?,
      loading: loading ?? this.loading,
      promptChecked: promptChecked ?? this.promptChecked,
      devicePrompted: devicePrompted ?? this.devicePrompted,
    );
  }
}

const Object _sentinel = Object();

class _AppliedReminder {
  const _AppliedReminder({
    required this.uid,
    required this.settings,
    required this.permission,
  });

  final String uid;
  final ReminderSettings settings;
  final ReminderPermissionStatus permission;
}

class ReminderController extends Notifier<ReminderUiState> {
  bool _initialized = false;
  _AppliedReminder? _lastApplied;
  Future<void>? _promptInFlight;
  /// Satu antrean untuk semua penerapan jadwal (auth, Home, resume, Profil).
  Future<void> _scheduleQueue = Future<void>.value();
  void Function(String? payload)? _onTap;

  @override
  ReminderUiState build() {
    // Langsung berlangganan stream auth (bukan ref.listen di dalam build):
    // tetap aktif walau tidak ada widget yang watch reminderControllerProvider,
    // misalnya saat logout/ganti akun dari Beranda.
    final authSub = ref.read(authGatewayProvider).authStateChanges().listen(
      (user) {
        unawaited(_enqueue(() => _handleAuthChange(user?.uid)));
      },
      onError: (error) {
        debugPrint('Reminder auth stream error: $error');
      },
    );
    ref.onDispose(authSub.cancel);
    return const ReminderUiState();
  }

  ReminderRepository get _repo => ref.read(reminderRepositoryProvider);

  Future<void> ensureInitialized({void Function(String? payload)? onTap}) async {
    if (onTap != null) _onTap = onTap;
    if (_initialized) return;
    final gateway = ref.read(reminderNotificationGatewayProvider);
    await gateway.initialize(
      onTap: (event) => _onTap?.call(event.payload),
    );
    _initialized = true;
  }

  Future<void> _enqueue(Future<void> Function() action) {
    final run = _scheduleQueue.then((_) async {
      if (!ref.mounted) return;
      await action();
    });
    _scheduleQueue = run.catchError((Object _) {});
    return run;
  }

  /// Baca uid saat task dimasukkan ke antrean, bukan saat dieksekusi, agar
  /// task lama tidak memakai uid baru sebelum event auth-nya diproses.
  Future<void> _enqueueForCurrentUser(
    Future<void> Function(String uid) action,
  ) {
    final uid = ref.read(authGatewayProvider).currentUser?.uid;
    return _enqueue(() async {
      if (uidIsMissing(uid)) return;
      await action(uid!);
    });
  }

  Future<void> _apply({
    required String uid,
    required ReminderSettings settings,
    required ReminderPermissionStatus permission,
  }) async {
    // Jangan menulis ulang pengaturan akun; hanya terapkan jadwal.
    await _repo.applyForUser(
      uid: uid,
      settings: settings,
      permissionStatus: permission,
    );
    if (!ref.mounted) return;
    _lastApplied = _AppliedReminder(
      uid: uid,
      settings: settings,
      permission: permission,
    );
  }

  Future<void> _handleAuthChange(String? nextUid) async {
    if (!ref.mounted) return;

    // null dari authStateChanges berarti belum login (termasuk event pertama
    // saat proses baru dibuka), logout, hapus akun, atau sesi berakhir.
    if (uidIsMissing(nextUid)) {
      try {
        await ensureInitialized();
        if (!ref.mounted) return;
        await _repo.cancelAllSchedules();
      } catch (e) {
        if (!ref.mounted) return;
        debugPrint('Reminder auth sync error: $e');
      }
      if (!ref.mounted) return;
      _lastApplied = null;
      state = state.copyWith(
        loadedUid: null,
        promptChecked: false,
        loading: false,
      );
      return;
    }

    final previous = _lastApplied;
    final uid = nextUid!;
    if (previous?.uid == uid) return;

    try {
      await ensureInitialized();
      if (!ref.mounted) return;
      // cancelAll hanya saat berpindah dari akun sebelumnya (ganti akun).
      if (previous != null && previous.uid != uid) {
        await _repo.cancelAllSchedules();
        if (!ref.mounted) return;
      }

      final settings = await _repo.loadSettings(uid);
      final permission = await _repo.getPermissionStatus();
      final prompted = await _repo.hasPromptedPermission();
      await _apply(uid: uid, settings: settings, permission: permission);
      if (!ref.mounted) return;
      state = state.copyWith(
        settings: settings,
        permissionStatus: permission,
        loadedUid: uid,
        loading: false,
        devicePrompted: prompted,
      );
    } catch (e) {
      if (!ref.mounted) return;
      debugPrint('Reminder auth sync error: $e');
    }
  }

  static bool uidIsMissing(String? uid) => uid == null || uid.isEmpty;

  Future<void> loadForCurrentUser() => _enqueueForCurrentUser((uid) async {
        state = state.copyWith(loading: true);
        try {
          await ensureInitialized();
          final settings = await _repo.loadSettings(uid);
          final permission = await _repo.getPermissionStatus();
          final prompted = await _repo.hasPromptedPermission();
          final last = _lastApplied;
          if (last == null ||
              last.uid != uid ||
              last.settings != settings ||
              last.permission != permission) {
            // Cold start / perubahan state: pastikan jadwal diterapkan.
            await _apply(uid: uid, settings: settings, permission: permission);
          }
          if (!ref.mounted) return;
          state = state.copyWith(
            settings: settings,
            permissionStatus: permission,
            loadedUid: uid,
            loading: false,
            devicePrompted: prompted,
          );
        } catch (e) {
          if (!ref.mounted) return;
          debugPrint('Reminder load error: $e');
          state = state.copyWith(loading: false);
        }
      });

  /// Dipanggil saat pertama masuk layar utama setelah login/daftar.
  /// Meminta izin sistem hanya jika belum pernah diminta di HP ini.
  Future<void> maybePromptPermissionOnFirstHomeEntry() {
    final existing = _promptInFlight;
    if (existing != null) return existing;
    final run = _enqueueForCurrentUser(_maybePromptPermissionOnFirstHomeEntry);
    _promptInFlight = run;
    return run.whenComplete(() {
      if (identical(_promptInFlight, run)) _promptInFlight = null;
    });
  }

  Future<void> _maybePromptPermissionOnFirstHomeEntry(String uid) async {
    if (!ref.mounted) return;
    try {
      await ensureInitialized();

      final prompted = await _repo.hasPromptedPermission();
      var permission = await _repo.getPermissionStatus();
      if (!prompted) {
        permission = await _repo.requestPermission();
      }
      final settings = await _repo.loadSettings(uid);
      await _apply(uid: uid, settings: settings, permission: permission);
      if (!ref.mounted) return;
      state = state.copyWith(
        settings: settings,
        permissionStatus: permission,
        loadedUid: uid,
        promptChecked: true,
        devicePrompted: true,
      );
    } catch (e) {
      if (!ref.mounted) return;
      debugPrint('Reminder prompt error: $e');
    }
  }

  Future<void> refreshPermissionStatus() => _enqueueForCurrentUser((uid) async {
        try {
          await ensureInitialized();
          final permission = await _repo.getPermissionStatus();
          final settings = await _repo.loadSettings(uid);
          final prompted = await _repo.hasPromptedPermission();
          final last = _lastApplied;
          final unchanged = last != null &&
              last.uid == uid &&
              last.settings == settings &&
              last.permission == permission;
          // Resume tanpa perubahan uid/settings/izin tidak membatalkan atau
          // menjadwalkan ulang. Cold start (_lastApplied == null) tetap apply.
          if (!unchanged) {
            await _apply(uid: uid, settings: settings, permission: permission);
          }
          if (!ref.mounted) return;
          state = state.copyWith(
            permissionStatus: permission,
            settings: settings,
            loadedUid: uid,
            devicePrompted: prompted,
          );
        } catch (e) {
          if (!ref.mounted) return;
          debugPrint('Reminder resume check error: $e');
        }
      });

  Future<void> requestPermissionFromUser() => _enqueueForCurrentUser((uid) async {
        try {
          await ensureInitialized();
          final result = await _repo.requestPermission();
          final settings = await _repo.loadSettings(uid);
          await _apply(uid: uid, settings: settings, permission: result);
          if (!ref.mounted) return;
          state = state.copyWith(
            permissionStatus: result,
            settings: settings,
            loadedUid: uid,
            devicePrompted: true,
          );
        } catch (e) {
          if (!ref.mounted) return;
          debugPrint('Reminder permission request error: $e');
        }
      });

  Future<void> setIncomeEnabled(bool enabled) async {
    await _updateSettings(
      (s) => s.copyWith(incomeEnabled: enabled),
      requestPermissionIfNeeded: enabled,
    );
  }

  Future<void> setExpenseEnabled(bool enabled) async {
    await _updateSettings(
      (s) => s.copyWith(expenseEnabled: enabled),
      requestPermissionIfNeeded: enabled,
    );
  }

  Future<void> setIncomeTime(TimeOfDay time) async {
    await _updateSettings(
      (s) => s.copyWith(incomeHour: time.hour, incomeMinute: time.minute),
      requestPermissionIfNeeded: false,
    );
  }

  Future<void> setExpenseTime(TimeOfDay time) async {
    await _updateSettings(
      (s) => s.copyWith(expenseHour: time.hour, expenseMinute: time.minute),
      requestPermissionIfNeeded: false,
    );
  }

  Future<void> _updateSettings(
    ReminderSettings Function(ReminderSettings) update, {
    required bool requestPermissionIfNeeded,
  }) => _enqueueForCurrentUser((uid) async {
        try {
          await ensureInitialized();

          var permission = await _repo.getPermissionStatus();
          if (requestPermissionIfNeeded && !permission.isGranted) {
            permission = await _repo.requestPermission();
          }

          final current = await _repo.loadSettings(uid);
          final next = update(current);
          await _repo.saveSettings(uid, next);
          final prompted = await _repo.hasPromptedPermission();
          await _apply(uid: uid, settings: next, permission: permission);
          if (!ref.mounted) return;
          state = state.copyWith(
            settings: next,
            permissionStatus: permission,
            loadedUid: uid,
            devicePrompted: prompted,
          );
        } catch (e) {
          if (!ref.mounted) return;
          debugPrint('Reminder update error: $e');
        }
      });

  Future<String?> getLaunchPayload() {
    return ref.read(reminderNotificationGatewayProvider).getLaunchPayload();
  }
}

final reminderControllerProvider =
    NotifierProvider<ReminderController, ReminderUiState>(
  ReminderController.new,
);
