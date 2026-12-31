import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/offline/offline_database.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/providers/auth_providers.dart';
import 'features/reminders/providers/reminder_providers.dart';
import 'features/transactions/providers/offline_sync_controller.dart';
import 'firebase_options.dart';
import 'shared/motion/app_motion.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  await OfflineDatabase.initialize();
  runApp(const ProviderScope(child: SukuTumbuhApp()));
}

class SukuTumbuhApp extends ConsumerStatefulWidget {
  const SukuTumbuhApp({super.key});

  @override
  ConsumerState<SukuTumbuhApp> createState() => _SukuTumbuhAppState();
}

class _SukuTumbuhAppState extends ConsumerState<SukuTumbuhApp>
    with WidgetsBindingObserver {
  ValueMotionSession _valueMotionSession = ValueMotionSession();
  String? _valueMotionSessionUid;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _sync();
      _initializeReminders();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _sync();
      if (ref.read(authGatewayProvider).currentUser != null) {
        unawaited(
          ref.read(reminderControllerProvider.notifier).refreshPermissionStatus(),
        );
      }
    }
  }

  void _sync() => ref.read(offlineSyncControllerProvider.notifier).sync();

  Future<void> _initializeReminders() async {
    final controller = ref.read(reminderControllerProvider.notifier);
    await controller.ensureInitialized(onTap: _openHomeFromReminder);
    final launchPayload = await controller.getLaunchPayload();
    if (launchPayload != null && mounted) {
      _openHomeFromReminder(launchPayload);
    }
  }

  void _openHomeFromReminder(String? payload) {
    if (!mounted) return;
    ref.read(appRouterProvider).go('/');
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authStateChangesProvider);
    final uid =
        auth.value?.uid ?? ref.read(authGatewayProvider).currentUser?.uid;
    if (uid != _valueMotionSessionUid) {
      _valueMotionSessionUid = uid;
      _valueMotionSession = ValueMotionSession();
    }

    return ValueMotionSessionScope(
      session: _valueMotionSession,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.dark,
          statusBarBrightness: Brightness.light,
        ),
        child: MaterialApp.router(
          title: 'SukuTumbuh',
          theme: AppTheme.light,
          locale: const Locale('id'),
          supportedLocales: const [Locale('id'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          routerConfig: ref.watch(appRouterProvider),
        ),
      ),
    );
  }
}
