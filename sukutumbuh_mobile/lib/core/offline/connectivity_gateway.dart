import 'package:connectivity_plus/connectivity_plus.dart';

/// Sinyal perubahan koneksi yang dipakai sebagai **pemicu** sinkronisasi.
/// Status offline yang sesungguhnya tetap dikonfirmasi dari hasil request
/// (WiFi terhubung tanpa internet tidak dianggap online hanya dari sinyal ini).
abstract class ConnectivityGateway {
  Future<bool> isConnected();

  Stream<bool> get onConnectedChanged;
}

class ConnectivityPlusGateway implements ConnectivityGateway {
  ConnectivityPlusGateway({Connectivity? connectivity})
      : _connectivity = connectivity ?? Connectivity();

  final Connectivity _connectivity;

  static bool _hasConnection(List<ConnectivityResult> results) =>
      results.isNotEmpty && results.any((r) => r != ConnectivityResult.none);

  @override
  Future<bool> isConnected() async =>
      _hasConnection(await _connectivity.checkConnectivity());

  @override
  Stream<bool> get onConnectedChanged => _connectivity.onConnectivityChanged.map(
        _hasConnection,
      );
}

/// Notifier status koneksi yang dapat diperbarui dari hasil request nyata,
/// bukan hanya dari sinyal `connectivity_plus`.
class OfflineConnectivityNotifier {
  bool _isOffline = false;
  DateTime? _lastSyncedAt;
  DateTime? _cachedAt;

  bool get isOffline => _isOffline;
  DateTime? get lastSyncedAt => _lastSyncedAt;
  DateTime? get cachedAt => _cachedAt;

  void reportOffline({DateTime? cachedAt}) {
    _isOffline = true;
    if (cachedAt != null) _cachedAt = cachedAt;
  }

  void reportOnline({DateTime? syncedAt, DateTime? cachedAt}) {
    _isOffline = false;
    if (syncedAt != null) _lastSyncedAt = syncedAt;
    if (cachedAt != null) _cachedAt = cachedAt;
  }
}
