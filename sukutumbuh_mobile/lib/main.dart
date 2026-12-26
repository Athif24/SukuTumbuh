import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/offline/offline_database.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'features/transactions/providers/offline_sync_controller.dart';
import 'firebase_options.dart';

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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sync();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _sync();
  }

  void _sync() => ref.read(offlineSyncControllerProvider.notifier).sync();

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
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
    );
  }
}
