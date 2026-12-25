import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/data/auth_gateway.dart';
import '../../auth/providers/auth_providers.dart';
import '../models/profile.dart';

/// Memuat profil /me dan menjamin data pengguna lama tidak pernah
/// ditampilkan setelah akun berganti.
class ProfileController extends Notifier<AsyncValue<Profile?>> {
  String? _loadedUid;
  bool _loading = false;

  @override
  AsyncValue<Profile?> build() {
    final subscription = ref.listen<AsyncValue<AppAuthUser?>>(
      authStateChangesProvider,
      (previous, next) {
        final uid = next.value?.uid;
        if (previous?.value?.uid == uid && _loadedUid == uid) return;
        Future.microtask(() => _handleAuthChanged(uid));
      },
    );
    ref.onDispose(subscription.close);
    return const AsyncData<Profile?>(null);
  }

  Future<void> _handleAuthChanged(String? uid) async {
    _clear();
    if (uid == null || ref.read(registrationInProgressProvider)) return;
    await load(force: true);
  }

  void _clear() {
    _loadedUid = null;
    state = const AsyncData<Profile?>(null);
  }

  Future<void> load({bool force = false}) async {
    final uid = ref.read(authGatewayProvider).currentUser?.uid;
    if (uid == null) {
      _clear();
      return;
    }
    if (!force && _loadedUid == uid && state.hasValue && state.value != null) {
      return;
    }
    if (_loading && !force) return;

    _loading = true;
    state = const AsyncLoading<Profile?>();
    try {
      final profile = await ref.read(profileApiProvider).getMe();
      if (ref.read(authGatewayProvider).currentUser?.uid != uid) return;
      _loadedUid = uid;
      state = AsyncData<Profile?>(profile);
    } catch (error, stackTrace) {
      if (ref.read(authGatewayProvider).currentUser?.uid != uid) return;
      state = AsyncError<Profile?>(error, stackTrace);
    } finally {
      _loading = false;
    }
  }

  Future<void> refresh({bool force = true}) => load(force: force);

  Future<void> updateName(String name) async {
    final uid = ref.read(authGatewayProvider).currentUser?.uid;
    if (uid == null) return;

    state = const AsyncLoading<Profile?>();
    try {
      final profile = await ref.read(authRepositoryProvider).updateName(name);
      if (ref.read(authGatewayProvider).currentUser?.uid != uid) return;
      _loadedUid = uid;
      state = AsyncData<Profile?>(profile);
    } catch (error, stackTrace) {
      if (ref.read(authGatewayProvider).currentUser?.uid != uid) return;
      state = AsyncError<Profile?>(error, stackTrace);
    }
  }

  Future<void> deleteAccount({
    required String email,
    required String password,
  }) async {
    await ref
        .read(authRepositoryProvider)
        .deleteAccount(email: email, password: password);
    // Tidak memanggil getMe() setelah DELETE /me.
    _clear();
  }
}

final profileControllerProvider =
    NotifierProvider<ProfileController, AsyncValue<Profile?>>(
      ProfileController.new,
    );
