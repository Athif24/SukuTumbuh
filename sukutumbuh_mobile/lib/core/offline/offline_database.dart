import 'package:sqflite/sqflite.dart';

/// Skema database offline lokal. Versi dinaikkan bila ada perubahan skema;
/// `onUpgrade` menambahkan kolom baru tanpa menghapus data yang sudah ada.
class OfflineDatabase {
  static const String fileName = 'sukutumbuh_offline.db';
  static const int version = 3;

  static const String tableCache = 'cache';
  static const String tableOutbox = 'outbox';
  static const String tableSavingsOutbox = 'savings_outbox';

  static Database? _instance;

  static Database get instance {
    final db = _instance;
    if (db == null) {
      throw StateError('OfflineDatabase.initialize() belum dipanggil');
    }
    return db;
  }

  static Future<Database> initialize({String? path}) async {
    return _instance ??= await open(path: path);
  }

  static Future<void> close() async {
    await _instance?.close();
    _instance = null;
  }

  static Future<Database> open({String? path}) async {
    final dir = await getDatabasesPath();
    final base = dir.endsWith('/') || dir.endsWith('\\') ? dir : '$dir/';
    final dbPath = path ?? '$base$fileName';
    return openDatabase(
      dbPath,
      version: version,
      onCreate: onCreate,
      onUpgrade: onUpgrade,
    );
  }

  static Future<void> onCreate(Database db, int newVersion) async {
    await db.execute('''
      CREATE TABLE cache (
        account_uid   TEXT NOT NULL,
        key           TEXT NOT NULL,
        payload       TEXT NOT NULL,
        updated_at_ms INTEGER NOT NULL,
        PRIMARY KEY (account_uid, key)
      )
    ''');

    await db.execute('''
      CREATE TABLE outbox (
        id             TEXT PRIMARY KEY,
        account_uid    TEXT NOT NULL,
        type           TEXT NOT NULL,
        amount         INTEGER NOT NULL,
        description    TEXT NOT NULL,
        date           TEXT NOT NULL,
        status         TEXT NOT NULL CHECK (
          status IN ('pending', 'sending', 'failed', 'pending_delete')
        ),
        attempted      INTEGER NOT NULL DEFAULT 0,
        server_confirmed INTEGER NOT NULL DEFAULT 0,
        failure_kind   TEXT,
        failure_reason TEXT,
        revision       INTEGER NOT NULL DEFAULT 1,
        created_at_ms  INTEGER NOT NULL,
        updated_at_ms  INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE INDEX idx_outbox_uid_status_created
        ON outbox (account_uid, status, created_at_ms)
    ''');

    await _createSavingsOutbox(db);
  }

  static Future<void> onUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      final columns = await db.rawQuery('PRAGMA table_info(outbox)');
      if (!columns.any((c) => c['name'] == 'server_confirmed')) {
        await db.execute(
          'ALTER TABLE outbox ADD COLUMN server_confirmed INTEGER NOT NULL DEFAULT 0',
        );
      }
    }
    if (oldVersion < 3) {
      await _createSavingsOutbox(db);
    }
  }

  /// Tabel antrean tabungan ditambahkan secara additive (v2 → v3) tanpa
  /// menyentuh `cache` maupun `outbox` transaksi yang sudah ada.
  static Future<void> _createSavingsOutbox(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS savings_outbox (
        id               TEXT PRIMARY KEY,
        account_uid      TEXT NOT NULL,
        operation        TEXT NOT NULL CHECK (
          operation IN ('create_target', 'delete_target', 'create_entry', 'delete_entry')
        ),
        target_id        TEXT NOT NULL,
        entry_id         TEXT,
        payload          TEXT NOT NULL DEFAULT '{}',
        status           TEXT NOT NULL CHECK (
          status IN ('pending', 'sending', 'failed', 'pending_delete')
        ),
        attempted        INTEGER NOT NULL DEFAULT 0,
        server_confirmed INTEGER NOT NULL DEFAULT 0,
        failure_code     TEXT,
        failure_reason   TEXT,
        revision         INTEGER NOT NULL DEFAULT 1,
        seq              INTEGER NOT NULL,
        created_at_ms    INTEGER NOT NULL,
        updated_at_ms    INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_savings_outbox_uid_status_seq
        ON savings_outbox (account_uid, status, seq)
    ''');
  }
}
