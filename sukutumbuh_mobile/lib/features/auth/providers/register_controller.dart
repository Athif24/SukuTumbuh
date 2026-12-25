import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../home/providers/profile_provider.dart';
import 'auth_providers.dart';

/// Menjalankan pendaftaran penuh di ProviderScope sehingga tidak terikat
/// pada widget yang bisa ter-dispose saat status login berubah.
class RegisterController extends AsyncNotifier<void> {
  @override
  Future<void> build() async {}

  Future<bool> register({
    required String name,
    required String email,
    required String password,
  }) async {
    ref.read(registrationInProgressProvider.notifier).set(true);
    state = const AsyncLoading<void>();
    try {
      await ref.read(authRepositoryProvider).register(
            name: name,
            email: email,
            password: password,
          );
      // Setelah PATCH /me, muat ulang profil agar Beranda memakai nama terbaru.
      await ref.read(profileControllerProvider.notifier).refresh(force: true);
      state = const AsyncData<void>(null);
      return true;
    } catch (error, stackTrace) {
      state = AsyncError<void>(error, stackTrace);
      return false;
    } finally {
      ref.read(registrationInProgressProvider.notifier).set(false);
    }
  }
}

final registerControllerProvider =
    AsyncNotifierProvider<RegisterController, void>(RegisterController.new);
