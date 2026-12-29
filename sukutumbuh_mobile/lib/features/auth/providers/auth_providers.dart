import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/dio_client.dart';
import '../../../core/offline/offline_providers.dart';
import '../data/auth_gateway.dart';
import '../data/auth_repository.dart';
import '../data/password_reset_api.dart';
import '../../home/data/profile_api.dart';
import '../../transactions/data/transactions_api.dart';
import '../../savings/data/savings_api.dart';

final authGatewayProvider = Provider<AuthGateway>(
  (ref) => FirebaseAuthGateway(FirebaseAuth.instance),
);

final dioProvider = Provider<Dio>(
  (ref) => DioClient.create(ref.read(authGatewayProvider)),
);

final profileApiProvider = Provider<ProfileApi>(
  (ref) => ProfileApi(ref.read(dioProvider)),
);

final transactionsApiProvider = Provider<TransactionsApi>(
  (ref) => TransactionsApi(ref.read(dioProvider)),
);

final savingsApiProvider = Provider<SavingsApi>(
  (ref) => SavingsApi(ref.read(dioProvider)),
);

final passwordResetApiProvider = Provider<PasswordResetApi>(
  (ref) => PasswordResetApi(ref.read(dioProvider)),
);

class PasswordResetCooldownNotifier extends Notifier<DateTime?> {
  @override
  DateTime? build() => null;

  void setUntil(DateTime until) => state = until;
}

/// Non-autoDispose: cooldown tetap berlaku saat berpindah layar
/// (Lupa sandi -> Masuk -> Lupa sandi lagi) selama sesi ProviderScope hidup.
final passwordResetCooldownProvider =
    NotifierProvider<PasswordResetCooldownNotifier, DateTime?>(
  PasswordResetCooldownNotifier.new,
);

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthRepository(
    ref.read(authGatewayProvider),
    ref.read(profileApiProvider),
    ref.read(offlineStoreProvider),
  ),
);

final authStateChangesProvider = StreamProvider<AppAuthUser?>(
  (ref) => ref.watch(authGatewayProvider).authStateChanges(),
);

class BoolNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) => state = value;
}

/// Menahan redirect router sampai seluruh urutan Daftar selesai.
final registrationInProgressProvider =
    NotifierProvider<BoolNotifier, bool>(BoolNotifier.new);
