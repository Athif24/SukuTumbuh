import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/offline/offline_providers.dart';
import '../../auth/data/auth_gateway.dart';
import '../../auth/providers/auth_providers.dart';
import '../../transactions/providers/offline_sync_controller.dart';
import '../models/profile.dart';

/// Memuat profil /me dan menjamin data pengguna lama tidak pernah
/// ditampilkan setelah akun berganti.
class ProfileController extends Notifier<AsyncValue<Profile?>> {
  String? _loadedUid;
  String? _loadingUid;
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

  /// True hanya pada pemuatan pertama untuk akun ini, bukan saat refresh.
  bool get isFirstLoad => state.isLoading && _loadedUid == null;

  /// True selama pemuatan pertama akun ini belum selesai (data/error/offline).
  bool get isFirstLoadPending =>
      _loadedUid == null &&
      ref.read(authGatewayProvider).currentUser?.uid != null;

  Future<void> _handleAuthChanged(String? uid) async {
    if (_loading && _loadingUid == uid && _loadedUid != uid) return;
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
    _loadingUid = uid;
    state = const AsyncLoading<Profile?>();
    try {
      final profile = await ref.read(profileApiProvider).getMe();
      if (ref.read(authGatewayProvider).currentUser?.uid != uid) return;
      _loadedUid = uid;
      state = AsyncData<Profile?>(profile);
    } catch (error, stackTrace) {
      if (ref.read(authGatewayProvider).currentUser?.uid != uid) return;
      if (error is BackendFailure && error.statusCode == null) {
        // Profil gagal dimuat saat offline tidak boleh menghalangi aplikasi dibuka.
        ref.read(offlineStatusProvider.notifier).reportOffline();
        state = const AsyncData<Profile?>(null);
        return;
      }
      state = AsyncError<Profile?>(error, stackTrace);
    } finally {
      _loading = false;
      _loadingUid = null;
    }
  }

  Future<void> refresh({bool force = true}) => load(force: force);

  Future<void> updateName(String name) async {
    final uid = ref.read(authGatewayProvider).currentUser?.uid;
    if (uid == null) return;

    final previous = state.value;
    try {
      final profile = await ref.read(authRepositoryProvider).updateName(name);
      if (ref.read(authGatewayProvider).currentUser?.uid != uid) return;
      _loadedUid = uid;
      state = AsyncData<Profile?>(profile);
    } catch (error) {
      if (ref.read(authGatewayProvider).currentUser?.uid != uid) return;
      // Pertahankan nama/profil lama saat gagal agar UI tidak kosong.
      state = AsyncData<Profile?>(previous);
      rethrow;
    }
  }

  Future<void> deleteAccount({
    required String email,
    required String password,
  }) async {
    ref.read(offlineSyncControllerProvider.notifier).cancelForCurrentUser();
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
