import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'gentle_page.dart';
import '../../features/auth/providers/auth_providers.dart';
import '../../features/auth/screens/forgot_password_screen.dart';
import '../../features/auth/screens/login_screen.dart';
import '../../features/auth/screens/register_screen.dart';
import '../../features/home/screens/home_screen.dart';
import '../../features/profile/screens/change_password_screen.dart';
import '../../features/profile/screens/profile_screen.dart';
import '../../features/savings/providers/savings_providers.dart';
import '../../features/savings/screens/savings_entry_form_screen.dart';
import '../../features/savings/screens/savings_screen.dart';
import '../../features/savings/screens/savings_target_detail_screen.dart';
import '../../features/savings/screens/savings_target_form_screen.dart';
import '../../features/shell/screens/main_shell_screen.dart';
import '../../features/statistics/screens/statistics_screen.dart';
import '../../features/transactions/models/transaction.dart';
import '../../features/transactions/screens/transaction_form_screen.dart';
import '../../features/transactions/screens/transactions_screen.dart';

const Set<String> _publicRoutes = {
  '/login',
  '/register',
  '/forgot-password',
};

/// UID efektif untuk router: saat cold start offline stream auth belum
/// memancarkan user, jadi fallback ke `currentUser`. Deduplikasi berdasarkan
/// uid mencegah GoRouter dibuat ulang saat stream akhirnya memancarkan uid sama.
final _routerAuthUidProvider = Provider<String?>((ref) {
  final async = ref.watch(authStateChangesProvider);
  return async.value?.uid ?? ref.read(authGatewayProvider).currentUser?.uid;
});

final appRouterProvider = Provider<GoRouter>((ref) {
  final uid = ref.watch(_routerAuthUidProvider);
  final registering = ref.watch(registrationInProgressProvider);

  return GoRouter(
    initialLocation: '/',
    redirect: (context, state) {
      final location = state.matchedLocation;

      if (registering) {
        return location == '/register' ? null : '/register';
      }
      if (uid == null) {
        return _publicRoutes.contains(location) ? null : '/login';
      }
      return _publicRoutes.contains(location) ? '/' : null;
    },
    routes: [
      GoRoute(
        path: '/login',
        pageBuilder: gentlePageBuilder((context, state) => const LoginScreen()),
      ),
      GoRoute(
        path: '/register',
        pageBuilder:
            gentlePageBuilder((context, state) => const RegisterScreen()),
      ),
      GoRoute(
        path: '/forgot-password',
        pageBuilder:
            gentlePageBuilder((context, state) => const ForgotPasswordScreen()),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            MainShellScreen(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/',
                pageBuilder:
                    gentlePageBuilder((context, state) => const HomeScreen()),
                routes: [
                  GoRoute(
                    path: 'profile',
                    pageBuilder: gentlePageBuilder(
                      (context, state) => const ProfileScreen(),
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/riwayat',
                pageBuilder: gentlePageBuilder(
                  (context, state) => const TransactionsScreen(),
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/catat',
                pageBuilder: gentlePageBuilder(
                  (context, state) => const TransactionFormScreen(),
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/statistik',
                pageBuilder: gentlePageBuilder(
                  (context, state) => const StatisticsScreen(),
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/nabung',
                pageBuilder: gentlePageBuilder(
                  (context, state) => const SavingsScreen(),
                ),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/profile/password',
        pageBuilder: gentlePageBuilder(
          (context, state) => const ChangePasswordScreen(),
        ),
      ),
      GoRoute(
        path: '/transactions/edit',
        pageBuilder: gentlePageBuilder((context, state) {
          final tx = state.extra as TransactionItem?;
          return TransactionFormScreen(initialTransaction: tx);
        }),
      ),
      GoRoute(
        path: '/savings/targets/new',
        pageBuilder: gentlePageBuilder(
          (context, state) => const SavingsTargetFormScreen(),
        ),
      ),
      GoRoute(
        path: '/savings/targets/edit',
        pageBuilder: gentlePageBuilder((context, state) {
          final target = state.extra as SavingsTargetView?;
          return SavingsTargetFormScreen(initialTarget: target);
        }),
      ),
      GoRoute(
        path: '/savings/targets/detail',
        pageBuilder: gentlePageBuilder(
          (context, state) => SavingsTargetDetailScreen(
            targetId: state.extra as String,
          ),
        ),
      ),
      GoRoute(
        path: '/savings/entries/new',
        pageBuilder: gentlePageBuilder(
          (context, state) => SavingsEntryFormScreen(
            args: state.extra as SavingsEntryFormArgs,
          ),
        ),
      ),
    ],
  );
});
