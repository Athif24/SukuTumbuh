import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'connectivity_gateway.dart';
import 'offline_database.dart';
import 'offline_store.dart';
import 'sqflite_offline_store.dart';

/// Dinisialisasi di `main()` sebelum `runApp`; di widget test di-override
/// dengan `FakeOfflineStore` agar tidak memakai SQLite/plugin native.
final offlineStoreProvider = Provider<OfflineStore>(
  (ref) => SqfliteOfflineStore(OfflineDatabase.instance),
);

final connectivityGatewayProvider = Provider<ConnectivityGateway>(
  (ref) => ConnectivityPlusGateway(),
);

class OfflineStatus {
  const OfflineStatus({
    this.isOffline = false,
    this.cachedAt,
    this.lastSyncedAt,
  });

  final bool isOffline;
  final DateTime? cachedAt;
  final DateTime? lastSyncedAt;

  OfflineStatus copyWith({
    bool? isOffline,
    DateTime? cachedAt,
    bool clearCachedAt = false,
    DateTime? lastSyncedAt,
  }) {
    return OfflineStatus(
      isOffline: isOffline ?? this.isOffline,
      cachedAt: clearCachedAt ? null : (cachedAt ?? this.cachedAt),
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    );
  }
}

class OfflineStatusNotifier extends Notifier<OfflineStatus> {
  @override
  OfflineStatus build() => const OfflineStatus();

  void reportOffline({DateTime? cachedAt}) {
    state = state.copyWith(
      isOffline: true,
      cachedAt: cachedAt,
    );
  }

  void reportOnline({DateTime? syncedAt, DateTime? cachedAt}) {
    state = state.copyWith(
      isOffline: false,
      cachedAt: cachedAt,
      lastSyncedAt: syncedAt,
    );
  }

  void setCachedAt(DateTime? cachedAt) {
    state = state.copyWith(cachedAt: cachedAt);
  }
}

final offlineStatusProvider =
    NotifierProvider<OfflineStatusNotifier, OfflineStatus>(
  OfflineStatusNotifier.new,
);

class QueueRevisionNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Dinaikkan setiap kali antrean berubah agar controller & UI langsung
/// menghitung ulang tanpa menunggu respons jaringan.
final queueRevisionProvider =
    NotifierProvider<QueueRevisionNotifier, int>(QueueRevisionNotifier.new);

/// Pesan informatif dari sinkronisasi tabungan (mis. antrean hapus tabungan
/// kena 409 lalu data server dimuat ulang). Dikonsumsi layar tabungan.
class SavingsSyncNoticeNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String message) => state = message;

  void clear() => state = null;
}

final savingsSyncNoticeProvider =
    NotifierProvider<SavingsSyncNoticeNotifier, String?>(
  SavingsSyncNoticeNotifier.new,
);
