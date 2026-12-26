import '../../features/savings/models/queued_savings.dart';
import '../../features/transactions/models/offline_snapshot.dart';
import '../../features/transactions/models/queued_transaction.dart';
import '../../features/transactions/models/transaction.dart';

/// Penyimpanan lokal per akun. Semua operasi wajib di-scope `uid`;
/// implementasi SQLite memakai WHERE account_uid = ? pada setiap query.
abstract class OfflineStore {
  /// Menjalankan beberapa operasi dalam satu transaksi DB atomik
  /// (mis. hapus baris antrean terkonfirmasi + simpan snapshot baru).
  /// `store` yang diterima callback terikat pada transaksi yang aktif.
  Future<T> transaction<T>(Future<T> Function(OfflineStore store) action);

  Future<void> saveCache(String uid, String key, String payload);

  Future<String?> readCache(String uid, String key);

  Future<void> deleteCache(String uid, String key);

  Future<void> saveSnapshot(String uid, OfflineSnapshot snapshot);

  Future<OfflineSnapshot?> readSnapshot(String uid);

  /// Antrean tampil/aktif. Secara default item `pendingDelete` disembunyikan.
  Future<List<QueuedTransaction>> readQueue(
    String uid, {
    bool includePendingDelete = false,
  });

  Future<QueuedTransaction?> getQueued(String uid, String id);

  /// Menambah catatan baru ber-UUID client dengan status `pending`.
  Future<void> enqueue({
    required String uid,
    required String id,
    required TransactionType type,
    required int amount,
    required String description,
    required String date,
    required DateTime now,
  });

  /// Mengambil satu baris untuk dikirim. Menaikkan `revision`, menandai
  /// `attempted = true`, dan mengubah status ke `sending` secara atomik.
  /// Mengembalikan revision baru bila CAS berhasil, atau `null` bila baris
  /// berubah/dihapus/sedang dikirim.
  Future<int?> markSending(
    String uid,
    String id, {
    required int expectedRevision,
  });

  /// Mengembalikan baris ke `pending` setelah error yang bisa dicoba lagi.
  Future<bool> markPending(
    String uid,
    String id, {
    required int expectedRevision,
  });

  /// Menandai POST sudah dikonfirmasi di server (201/200) namun snapshot gagal
  /// diambil: kembali ke `pending` dengan `attempted = true` dan
  /// `serverConfirmed = true` agar tidak dihitung dua kali ke saldo.
  Future<bool> markServerConfirmed(
    String uid,
    String id, {
    required int expectedRevision,
  });

  /// Menandai `failed` untuk 400/409; item lain tetap diproses.
  Future<bool> markFailed(
    String uid,
    String id, {
    required int expectedRevision,
    required QueueFailureKind kind,
    String? reason,
  });

  /// Ubah isi antrean (atau perbaiki item gagal).
  /// `newId` hanya diperbolehkan untuk item 409 (`conflict`) dan wajib UUID baru.
  /// `resetToPending` dipakai saat memperbaiki item `failed`.
  /// `clearAttempted` dipakai bersama `newId` (UUID baru belum pernah dicoba).
  Future<bool> updateQueued(
    String uid,
    String id, {
    required int expectedRevision,
    TransactionType? type,
    int? amount,
    String? description,
    String? date,
    String? newId,
    bool resetToPending = false,
    bool clearAttempted = false,
    bool clearServerConfirmed = false,
    DateTime? now,
  });

  /// Permintaan hapus pengguna:
  /// - belum pernah dicoba kirim → baris langsung dibuang (return `true`);
  /// - sudah pernah dicoba kirim → status `pending_delete`, baris tetap ada
  ///   untuk DELETE /transactions/:id saat online (return `false`).
  /// Item `sending` ditolak (return `null`).
  Future<bool?> requestDelete(
    String uid,
    String id, {
    int? expectedRevision,
  });

  /// Hapus baris setelah server mengonfirmasi (201/200/204/404) atau DELETE
  /// lokal pada item yang belum pernah dicoba kirim.
  Future<bool> removeQueued(
    String uid,
    String id, {
    int? expectedRevision,
  });

  Future<List<QueuedTransaction>> readPendingDelete(String uid);

  /// Jumlah catatan antrean transaksi + tabungan yang belum terselesaikan
  /// (termasuk `failed`, tidak termasuk `pendingDelete`) untuk peringatan saat
  /// logout / hapus akun.
  Future<int> pendingCount(String uid);

  /// Reset baris `sending` yang tertinggal saat aplikasi ditutup di tengah POST.
  Future<void> resetStaleSending(String uid);

  // --- Antrean tabungan (tabel terpisah, tidak mencampur outbox transaksi) ---

  /// Antrean tabungan tampil/aktif; `pendingDelete` disembunyikan.
  /// Diurutkan berdasarkan `seq` (urutan dibuat).
  Future<List<SavingsQueueItem>> readSavingsQueue(
    String uid, {
    bool includePendingDelete = false,
  });

  Future<SavingsQueueItem?> getQueuedSavings(String uid, String id);

  /// Menambah catatan tabungan baru dengan status `pending`, `revision = 1`,
  /// dan `seq` monotonik yang ditetapkan store.
  Future<SavingsQueueItem> enqueueSavings({
    required String uid,
    required String id,
    required SavingsOperation operation,
    required String targetId,
    required Map<String, dynamic> payload,
    required DateTime now,
    String? entryId,
    bool attempted = false,
  });

  Future<int?> markSavingsSending(
    String uid,
    String id, {
    required int expectedRevision,
  });

  Future<bool> markSavingsPending(
    String uid,
    String id, {
    required int expectedRevision,
  });

  /// POST sudah dikonfirmasi server (201/200) namun snapshot gagal diambil.
  Future<bool> markSavingsServerConfirmed(
    String uid,
    String id, {
    required int expectedRevision,
  });

  Future<bool> markSavingsFailed(
    String uid,
    String id, {
    required int expectedRevision,
    required SavingsFailureCode kind,
    String? reason,
  });

  /// Ubah payload target di antrean (atau perbaiki item gagal dengan UUID baru
  /// untuk `ID_CONFLICT`). Tidak dipakai untuk data yang sudah di server.
  Future<bool> updateQueuedSavings(
    String uid,
    String id, {
    required int expectedRevision,
    Map<String, dynamic>? payload,
    String? newId,
    bool resetToPending = false,
    bool clearAttempted = false,
    bool clearServerConfirmed = false,
    DateTime? now,
  });

  /// Permintaan hapus item antrean tabungan:
  /// - belum pernah `attempted` → buang lokal (return `true`);
  /// - sudah `attempted` → `pending_delete` untuk DELETE saat online (`false`);
  /// - sedang `sending` → ditolak (`null`).
  Future<bool?> requestDeleteSavings(
    String uid,
    String id, {
    int? expectedRevision,
  });

  Future<bool> removeQueuedSavings(
    String uid,
    String id, {
    int? expectedRevision,
  });

  Future<List<SavingsQueueItem>> readSavingsPendingDelete(String uid);

  Future<void> resetStaleSavingsSending(String uid);

  /// Hapus seluruh cache & antrean milik satu akun (hapus akun).
  Future<void> clearAccount(String uid);
}
