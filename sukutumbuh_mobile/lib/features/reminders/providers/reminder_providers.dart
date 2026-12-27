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

class ReminderController extends Notifier<ReminderUiState> {
  bool _initialized = false;
  bool _seenAuthEvent = false;
  String? _lastAppliedUid;
  Future<void>? _promptInFlight;
  Future<void> _authSync = Future<void>.value();
  void Function(String? payload)? _onTap;

  @override
  ReminderUiState build() {
    // Langsung berlangganan stream auth (bukan ref.listen di dalam build):
    // tetap aktif walau tidak ada widget yang watch reminderControllerProvider,
    // misalnya saat logout/ganti akun dari Beranda.
    final authSub = ref.read(authGatewayProvider).authStateChanges().listen(
      (user) {
        _authSync = _authSync.then((_) => _handleAuthChange(user?.uid));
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

  Future<void> _handleAuthChange(String? nextUid) async {
    if (!ref.mounted) return;
    // FirebaseAuth sempat memancarkan null saat memulihkan sesi; jangan
    // membatalkan jadwal yang sudah ada sebelum uid asli terbaca.
    if (!_seenAuthEvent && uidIsMissing(nextUid)) {
      _seenAuthEvent = true;
      return;
    }
    _seenAuthEvent = true;
    if (_lastAppliedUid == nextUid) return;

    try {
      await ensureInitialized();
      if (!ref.mounted) return;
      final repo = _repo;
      // Selalu batalkan jadwal dulu (keluar/hapus/ganti akun/sesi berakhir).
      await repo.cancelAllSchedules();
      if (!ref.mounted) return;

      if (uidIsMissing(nextUid)) {
        _lastAppliedUid = null;
        state = state.copyWith(loadedUid: null, promptChecked: false);
        return;
      }

      final uid = nextUid!;
      final settings = await repo.loadSettings(uid);
      final permission = await repo.getPermissionStatus();
      final prompted = await repo.hasPromptedPermission();
      // Jangan menulis ulang pengaturan akun; hanya terapkan jadwal.
      await repo.applyForUser(
        uid: uid,
        settings: settings,
        permissionStatus: permission,
      );
      if (!ref.mounted) return;
      _lastAppliedUid = uid;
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
      if (uidIsMissing(nextUid)) {
        _lastAppliedUid = null;
        state = state.copyWith(loadedUid: null);
      }
    }
  }

  static bool uidIsMissing(String? uid) => uid == null || uid.isEmpty;

  Future<void> loadForCurrentUser() async {
    final uid = ref.read(authGatewayProvider).currentUser?.uid;
    if (uid == null) return;
    state = state.copyWith(loading: true);
    final settings = await _repo.loadSettings(uid);
    final permission = await _repo.getPermissionStatus();
    final prompted = await _repo.hasPromptedPermission();
    state = state.copyWith(
      settings: settings,
      permissionStatus: permission,
      loadedUid: uid,
      loading: false,
      devicePrompted: prompted,
    );
  }

  /// Dipanggil saat pertama masuk layar utama setelah login/daftar.
  /// Meminta izin sistem hanya jika belum pernah diminta di HP ini.
  Future<void> maybePromptPermissionOnFirstHomeEntry() {
    final existing = _promptInFlight;
    if (existing != null) return existing;
    final run = _authSync.then((_) => _maybePromptPermissionOnFirstHomeEntry());
    _promptInFlight = run;
    // Perubahan auth berikutnya menunggu prompt selesai agar tidak saling menimpa.
    _authSync = run;
    return run.whenComplete(() {
      if (identical(_promptInFlight, run)) _promptInFlight = null;
    });
  }

  Future<void> _maybePromptPermissionOnFirstHomeEntry() async {
    if (!ref.mounted) return;
    final uid = ref.read(authGatewayProvider).currentUser?.uid;
    if (uid == null) return;
    try {
      await ensureInitialized();

      final prompted = await _repo.hasPromptedPermission();
      final permission = await _repo.getPermissionStatus();
      if (!prompted) {
        final result = await _repo.requestPermission();
        final settings = await _repo.loadSettings(uid);
        await _repo.applyForUser(
          uid: uid,
          settings: settings,
          permissionStatus: result,
        );
        state = state.copyWith(
          settings: settings,
          permissionStatus: result,
          loadedUid: uid,
          promptChecked: true,
          devicePrompted: true,
        );
        return;
      }

      // Sudah pernah diminta: jangan minta lagi, cukup sinkronkan status/jadwal.
      final settings = await _repo.loadSettings(uid);
      await _repo.applyForUser(
        uid: uid,
        settings: settings,
        permissionStatus: permission,
      );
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

  Future<void> refreshPermissionStatus() async {
    final uid = ref.read(authGatewayProvider).currentUser?.uid;
    if (uid == null) return;
    await ensureInitialized();
    final permission = await _repo.getPermissionStatus();
    final settings =
        state.loadedUid == uid ? state.settings : await _repo.loadSettings(uid);
    final prompted = await _repo.hasPromptedPermission();
    await _repo.applyForUser(
      uid: uid,
      settings: settings,
      permissionStatus: permission,
    );
    state = state.copyWith(
      permissionStatus: permission,
      settings: settings,
      loadedUid: uid,
      devicePrompted: prompted,
    );
  }

  Future<void> requestPermissionFromUser() async {
    final uid = ref.read(authGatewayProvider).currentUser?.uid;
    if (uid == null) return;
    await ensureInitialized();
    final result = await _repo.requestPermission();
    final settings =
        state.loadedUid == uid ? state.settings : await _repo.loadSettings(uid);
    await _repo.applyForUser(
      uid: uid,
      settings: settings,
      permissionStatus: result,
    );
    state = state.copyWith(
      permissionStatus: result,
      settings: settings,
      loadedUid: uid,
      devicePrompted: true,
    );
  }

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
  }) async {
    final uid = ref.read(authGatewayProvider).currentUser?.uid;
    if (uid == null) return;
    await ensureInitialized();

    var permission = await _repo.getPermissionStatus();
    if (requestPermissionIfNeeded && !permission.isGranted) {
      permission = await _repo.requestPermission();
    }

    final current =
        state.loadedUid == uid ? state.settings : await _repo.loadSettings(uid);
    final next = update(current);
    await _repo.saveSettings(uid, next);
    final prompted = await _repo.hasPromptedPermission();
    await _repo.applyForUser(
      uid: uid,
      settings: next,
      permissionStatus: permission,
    );
    state = state.copyWith(
      settings: next,
      permissionStatus: permission,
      loadedUid: uid,
      devicePrompted: prompted,
    );
  }

  Future<String?> getLaunchPayload() {
    return ref.read(reminderNotificationGatewayProvider).getLaunchPayload();
  }
}

final reminderControllerProvider =
    NotifierProvider<ReminderController, ReminderUiState>(
  ReminderController.new,
);
