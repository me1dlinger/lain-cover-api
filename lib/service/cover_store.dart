import 'dart:ffi';
import 'dart:io';

import '../model/cover_image.dart';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqlite3/open.dart' as sqlite_open;
import 'package:sqlite3/sqlite3.dart';

import '../model/cover_record.dart';

/// SQLite index plus the content-addressed file tree under `data/covers`.
///
/// The index stores key hashes only. Artist and album are additionally reduced
/// to opaque SHA-256 tags so the console can search by them without keeping the
/// plain text on disk. Files are written before the row that points at them,
/// and a startup pass removes rows whose files disappeared.
class CoverStore {
  CoverStore({required this.directory});

  /// Data directory: `index.sqlite` and `covers/` live here.
  final Directory directory;

  Database? _db;
  bool _open = false;
  static bool _loaderConfigured = false;

  Directory get coversDirectory =>
      Directory(p.join(directory.path, 'covers'));

  bool get isOpen => _open;

  Future<void> open() async {
    if (_open) {
      return;
    }
    await directory.create(recursive: true);
    await coversDirectory.create(recursive: true);
    _configureLinuxLoader();
    final db = sqlite3.open(p.join(directory.path, 'index.sqlite'));
    db.execute('PRAGMA journal_mode = WAL');
    db.execute('PRAGMA synchronous = NORMAL');
    db.execute('PRAGMA busy_timeout = 3000');
    db.execute('''
      CREATE TABLE IF NOT EXISTS covers (
        key_hash TEXT PRIMARY KEY,
        hash TEXT NOT NULL,
        artist_tag TEXT NOT NULL DEFAULT '',
        album_tag TEXT NOT NULL DEFAULT '',
        artist_text TEXT NOT NULL DEFAULT '',
        album_text TEXT NOT NULL DEFAULT '',
        width INTEGER NOT NULL,
        height INTEGER NOT NULL,
        bytes INTEGER NOT NULL,
        hits INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        used_at TEXT NOT NULL,
        original_ext TEXT NOT NULL DEFAULT 'jpg'
      )
    ''');
    db.execute('CREATE INDEX IF NOT EXISTS covers_hash ON covers(hash)');
    db.execute(
      'CREATE INDEX IF NOT EXISTS covers_artist ON covers(artist_tag)',
    );
    db.execute('CREATE INDEX IF NOT EXISTS covers_album ON covers(album_tag)');
    db.execute('CREATE INDEX IF NOT EXISTS covers_used ON covers(used_at)');
    db.execute('''
      CREATE TABLE IF NOT EXISTS meta (
        key TEXT PRIMARY KEY,
        value INTEGER NOT NULL
      )
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS daily_uploads (
        day TEXT PRIMARY KEY,
        uploads INTEGER NOT NULL
      )
    ''');
    _migrate(db);
    _db = db;
    _open = true;
    _reconcile();
  }

  void close() {
    _db?.dispose();
    _db = null;
    _open = false;
  }

  Database get _database {
    final db = _db;
    if (db == null) {
      throw StateError('cover store is not open');
    }
    return db;
  }

  // ---------------------------------------------------------------- queries

  CoverRecord? findByKey(String keyHash) {
    final rows = _database.select(
      'SELECT * FROM covers WHERE key_hash = ? LIMIT 1',
      [keyHash],
    );
    return rows.isEmpty ? null : CoverRecord.fromRow(rows.first);
  }

  CoverRecord? findByHash(String hash) {
    final rows = _database.select(
      'SELECT * FROM covers WHERE hash = ? LIMIT 1',
      [hash],
    );
    return rows.isEmpty ? null : CoverRecord.fromRow(rows.first);
  }

  List<CoverRecord> rowsForHash(String hash) => _database
      .select('SELECT * FROM covers WHERE hash = ?', [hash])
      .map(CoverRecord.fromRow)
      .toList();

  List<CoverRecord> list({
    String? hashPrefix,
    String? artistTag,
    String? albumTag,
    int limit = 60,
    int offset = 0,
  }) {
    final filters = _filters(
      hashPrefix: hashPrefix,
      artistTag: artistTag,
      albumTag: albumTag,
    );
    final rows = _database.select(
      'SELECT * FROM covers ${filters.$1} '
      'ORDER BY updated_at DESC, hash ASC LIMIT ? OFFSET ?',
      [...filters.$2, limit.clamp(1, 200), offset < 0 ? 0 : offset],
    );
    return rows.map(CoverRecord.fromRow).toList();
  }

  int count({String? hashPrefix, String? artistTag, String? albumTag}) {
    final filters = _filters(
      hashPrefix: hashPrefix,
      artistTag: artistTag,
      albumTag: albumTag,
    );
    final rows = _database.select(
      'SELECT COUNT(*) AS total FROM covers ${filters.$1}',
      filters.$2,
    );
    return rows.first['total'] as int;
  }

  /// Images grouped by content hash, newest update first.
  List<CoverImage> listImages({
    String? hashPrefix,
    String? artistTag,
    String? albumTag,
    int limit = 60,
    int offset = 0,
  }) {
    final filters = _imageFilters(
      hashPrefix: hashPrefix,
      artistTag: artistTag,
      albumTag: albumTag,
    );
    final rows = _database.select(
      'SELECT hash, MAX(width) AS width, MAX(height) AS height, '
      'MAX(bytes) AS bytes, SUM(hits) AS hits, COUNT(*) AS key_count, '
      'MAX(original_ext) AS original_ext, MIN(created_at) AS created_at, '
      'MAX(updated_at) AS updated_at, MAX(used_at) AS used_at '
      'FROM covers ${filters.$1} GROUP BY hash '
      'ORDER BY MAX(updated_at) DESC, hash ASC LIMIT ? OFFSET ?',
      [...filters.$2, limit.clamp(1, 200), offset < 0 ? 0 : offset],
    );
    return rows.map(CoverImage.fromRow).toList();
  }

  int countImages({String? hashPrefix, String? artistTag, String? albumTag}) {
    final filters = _imageFilters(
      hashPrefix: hashPrefix,
      artistTag: artistTag,
      albumTag: albumTag,
    );
    final rows = _database.select(
      'SELECT COUNT(DISTINCT hash) AS total FROM covers ${filters.$1}',
      filters.$2,
    );
    return rows.first['total'] as int;
  }

  /// Every distinct artist attached to [hash], named entries first.
  List<CoverLabel> artistsForHash(String hash) => _labels(
    'SELECT artist_tag AS tag, MAX(artist_text) AS name FROM covers '
    'WHERE hash = ? GROUP BY artist_tag',
    hash,
  );

  /// Every distinct album attached to [hash].
  List<CoverLabel> albumsForHash(String hash) => _labels(
    'SELECT album_tag AS tag, MAX(album_text) AS name FROM covers '
    'WHERE hash = ? GROUP BY album_tag',
    hash,
  );

  List<CoverLabel> _labels(String sql, String hash) {
    final labels = _database
        .select(sql, [hash])
        .map(
          (row) => CoverLabel(
            name: row['name'] as String? ?? '',
            tag: row['tag'] as String? ?? '',
          ),
        )
        .where((label) => label.tag.isNotEmpty)
        .toList();
    // Named entries first, then the ones stored before labels existed.
    labels.sort((a, b) {
      if (a.name.isEmpty != b.name.isEmpty) {
        return a.name.isEmpty ? 1 : -1;
      }
      return a.name.compareTo(b.name);
    });
    return labels;
  }

  bool hasMissingLabels() {
    final row = _database.select(
      "SELECT COUNT(*) AS total FROM covers WHERE artist_text = '' "
      "AND album_text = ''",
    ).first;
    return (row['total'] as int? ?? 0) > 0;
  }

  /// Fills display names for keys stored before the label columns existed.
  int applyLabels(Map<String, (String, String)> byKeyHash) {
    if (byKeyHash.isEmpty) {
      return 0;
    }
    final statement = _database.prepare(
      "UPDATE covers SET artist_text = ?, album_text = ? "
      "WHERE key_hash = ? AND artist_text = '' AND album_text = ''",
    );
    var changed = 0;
    try {
      for (final entry in byKeyHash.entries) {
        statement.execute([
          entry.value.$1,
          entry.value.$2,
          entry.key,
        ]);
        changed += _database.updatedRows;
      }
    } finally {
      statement.dispose();
    }
    return changed;
  }

  (String, List<Object?>) _imageFilters({
    String? hashPrefix,
    String? artistTag,
    String? albumTag,
  }) {
    final where = <String>[];
    final args = <Object?>[];
    if (hashPrefix != null && hashPrefix.isNotEmpty) {
      where.add('hash LIKE ?');
      args.add('$hashPrefix%');
    }
    if (artistTag != null && artistTag.isNotEmpty) {
      where.add(
        'hash IN (SELECT hash FROM covers WHERE artist_tag = ?)',
      );
      args.add(artistTag);
    }
    if (albumTag != null && albumTag.isNotEmpty) {
      where.add(
        'hash IN (SELECT hash FROM covers WHERE album_tag = ?)',
      );
      args.add(albumTag);
    }
    final clause = where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}';
    return (clause, args);
  }

  (String, List<Object?>) _filters({
    String? hashPrefix,
    String? artistTag,
    String? albumTag,
  }) {
    final where = <String>[];
    final args = <Object?>[];
    if (hashPrefix != null && hashPrefix.isNotEmpty) {
      where.add('hash LIKE ?');
      args.add('$hashPrefix%');
    }
    if (artistTag != null && artistTag.isNotEmpty) {
      where.add('artist_tag = ?');
      args.add(artistTag);
    }
    if (albumTag != null && albumTag.isNotEmpty) {
      where.add('album_tag = ?');
      args.add(albumTag);
    }
    return (where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}', args);
  }

  // --------------------------------------------------------------- mutations

  CoverRecord insertIfAbsent({
    required String keyHash,
    required String hash,
    required String artistTag,
    required String albumTag,
    required int width,
    required int height,
    required int bytes,
    required String originalExt,
    String artistText = '',
    String albumText = '',
  }) {
    final now = DateTime.now().toUtc().toIso8601String();
    _database.execute(
      'INSERT OR IGNORE INTO covers '
      '(key_hash, hash, artist_tag, album_tag, artist_text, album_text, width, '
      'height, bytes, hits, created_at, updated_at, used_at, original_ext) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?, ?, ?)',
      [
        keyHash,
        hash,
        artistTag,
        albumTag,
        artistText,
        albumText,
        width,
        height,
        bytes,
        now,
        now,
        now,
        originalExt,
      ],
    );
    return findByKey(keyHash)!;
  }

  CoverRecord replaceKey({
    required String keyHash,
    required String hash,
    required String artistTag,
    required String albumTag,
    required int width,
    required int height,
    required int bytes,
    required String originalExt,
    String artistText = '',
    String albumText = '',
  }) {
    final now = DateTime.now().toUtc().toIso8601String();
    _database.execute(
      'UPDATE covers SET hash = ?, artist_tag = ?, album_tag = ?, width = ?, '
      'height = ?, bytes = ?, hits = 0, updated_at = ?, used_at = ?, '
      'original_ext = ?, artist_text = ?, album_text = ? WHERE key_hash = ?',
      [
        hash,
        artistTag,
        albumTag,
        width,
        height,
        bytes,
        now,
        now,
        originalExt,
        artistText,
        albumText,
        keyHash,
      ],
    );
    return findByKey(keyHash)!;
  }

  void recordUse(String keyHash) {
    _database.execute(
      'UPDATE covers SET hits = hits + 1, used_at = ? WHERE key_hash = ?',
      [DateTime.now().toUtc().toIso8601String(), keyHash],
    );
  }

  void touchHash(String hash) {
    _database.execute('UPDATE covers SET used_at = ? WHERE hash = ?', [
      DateTime.now().toUtc().toIso8601String(),
      hash,
    ]);
  }

  /// Deletes every key that points at [hash] and the image files themselves.
  int deleteByHash(String hash) {
    final rows = rowsForHash(hash);
    if (rows.isEmpty) {
      return 0;
    }
    _database.execute('DELETE FROM covers WHERE hash = ?', [hash]);
    deleteFiles(hash);
    return rows.length;
  }

  bool deleteKey(String keyHash) {
    final row = findByKey(keyHash);
    if (row == null) {
      return false;
    }
    _database.execute('DELETE FROM covers WHERE key_hash = ?', [keyHash]);
    if (rowsForHash(row.hash).isEmpty) {
      deleteFiles(row.hash);
    }
    return true;
  }

  /// Removes least-recently-used keys until the stored image bytes fit.
  void enforceLimit(int maxBytes) {
    var total = totalBytes();
    while (total > maxBytes) {
      final rows = _database.select(
        'SELECT * FROM covers ORDER BY used_at ASC, key_hash ASC LIMIT 1',
      );
      if (rows.isEmpty) {
        break;
      }
      final row = CoverRecord.fromRow(rows.first);
      _database.execute('DELETE FROM covers WHERE key_hash = ?', [
        row.keyHash,
      ]);
      if (rowsForHash(row.hash).isEmpty) {
        deleteFiles(row.hash);
      }
      final next = totalBytes();
      if (next >= total) {
        break;
      }
      total = next;
    }
  }

  // ------------------------------------------------------------- statistics

  /// Distinct images, key count and stored bytes.
  ({int images, int keys, int bytes}) usage() {
    final images = _database.select(
      'SELECT COUNT(*) AS c, COALESCE(SUM(bytes), 0) AS b '
      'FROM (SELECT MAX(bytes) AS bytes FROM covers GROUP BY hash)',
    ).first;
    final keys =
        _database.select('SELECT COUNT(*) AS c FROM covers').first['c'] as int;
    return (
      images: images['c'] as int,
      keys: keys,
      bytes: images['b'] as int,
    );
  }

  int totalBytes() => usage().bytes;

  void bumpCounter(String name, [int delta = 1]) {
    _database.execute(
      'INSERT INTO meta (key, value) VALUES (?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = value + ?',
      [name, delta, delta],
    );
  }

  int counter(String name) {
    final rows = _database.select(
      'SELECT value FROM meta WHERE key = ?',
      [name],
    );
    return rows.isEmpty ? 0 : rows.first['value'] as int;
  }

  void bumpDailyUploads(DateTime at) {
    final day = _dayKey(at.toUtc());
    _database.execute(
      'INSERT INTO daily_uploads (day, uploads) VALUES (?, 1) '
      'ON CONFLICT(day) DO UPDATE SET uploads = uploads + 1',
      [day],
    );
  }

  Map<String, int> dailyUploads() {
    final rows = _database.select('SELECT day, uploads FROM daily_uploads');
    return {
      for (final row in rows) row['day'] as String: row['uploads'] as int,
    };
  }

  // ------------------------------------------------------------------- files

  String imageDirectory(String hash) =>
      p.join(coversDirectory.path, hash.substring(0, 2));

  /// `size == null` is the alias served by `/covers/<hash>.jpg`.
  String imagePath(String hash, int? size) => p.join(
    imageDirectory(hash),
    size == null ? '$hash.jpg' : '${hash}_$size.jpg',
  );

  String originalPath(String hash, String extension) =>
      p.join(imageDirectory(hash), '${hash}_orig.$extension');

  void writeImage({
    required String hash,
    required Map<int, Uint8List> thumbs,
    required Uint8List original,
    required String originalExt,
    required int defaultSize,
  }) {
    final dir = Directory(imageDirectory(hash));
    dir.createSync(recursive: true);
    for (final entry in thumbs.entries) {
      _writeAtomic(File(imagePath(hash, entry.key)), entry.value);
    }
    // `/covers/<hash>.jpg` is the immutable alias for the default size. It is
    // written as a real file (not a symlink) so the container image and any
    // backup tool see plain data.
    final aliasBytes = thumbs[defaultSize] ?? thumbs.values.last;
    final alias = File(imagePath(hash, null));
    if (!alias.existsSync()) {
      _writeAtomic(alias, aliasBytes);
    }
    _writeAtomic(File(originalPath(hash, originalExt)), original);
  }

  void deleteFiles(String hash) {
    final dir = Directory(imageDirectory(hash));
    if (!dir.existsSync()) {
      return;
    }
    for (final entity in dir.listSync()) {
      if (entity is! File) {
        continue;
      }
      final name = p.basename(entity.path);
      if (name == '$hash.jpg' || name.startsWith('${hash}_')) {
        try {
          entity.deleteSync();
        } catch (e) {
          stderr.writeln('[lain-cover-api] could not delete ${entity.path}: $e');
        }
      }
    }
  }

  void _writeAtomic(File destination, List<int> bytes) {
    destination.parent.createSync(recursive: true);
    final temp = File(
      '${destination.path}.tmp-$pid-${Random().nextInt(1 << 30)}',
    );
    try {
      temp.writeAsBytesSync(bytes, flush: true);
      temp.renameSync(destination.path);
    } catch (_) {
      if (temp.existsSync()) {
        try {
          temp.deleteSync();
        } catch (_) {
          // Best effort: a stale temp file is ignored by the index.
        }
      }
      rethrow;
    }
  }

  /// Adds the display-name columns to an index created before they existed.
  ///
  /// Runs on the freshly opened [db] before it becomes the active handle, so
  /// the very first query after `open()` already sees the new columns.
  void _migrate(Database db) {
    final columns = db
        .select('PRAGMA table_info(covers)')
        .map((row) => row['name'] as String?)
        .whereType<String>()
        .toSet();
    for (final column in const ['artist_text', 'album_text']) {
      if (!columns.contains(column)) {
        db.execute(
          "ALTER TABLE covers ADD COLUMN $column TEXT NOT NULL DEFAULT ''",
        );
      }
    }
  }

  /// Drops rows whose image alias vanished (index follows files, not the
  /// other way round). Orphan files are left alone.
  void _reconcile() {
    final rows = _database.select('SELECT key_hash, hash FROM covers');
    final removed = <String>[];
    for (final row in rows) {
      final hash = row['hash'] as String;
      if (!File(imagePath(hash, null)).existsSync()) {
        removed.add(row['key_hash'] as String);
      }
    }
    for (final keyHash in removed) {
      _database.execute('DELETE FROM covers WHERE key_hash = ?', [keyHash]);
    }
    if (removed.isNotEmpty) {
      stderr.writeln(
        '[lain-cover-api] dropped ${removed.length} cover rows with missing files',
      );
    }
  }

  static String _dayKey(DateTime utc) =>
      '${utc.year.toString().padLeft(4, '0')}-'
      '${utc.month.toString().padLeft(2, '0')}-'
      '${utc.day.toString().padLeft(2, '0')}';

  static void _configureLinuxLoader() {
    if (_loaderConfigured || !Platform.isLinux) {
      return;
    }
    _loaderConfigured = true;
    sqlite_open.open.overrideFor(sqlite_open.OperatingSystem.linux, () {
      try {
        return DynamicLibrary.open('libsqlite3.so');
      } catch (_) {
        return DynamicLibrary.open('libsqlite3.so.0');
      }
    });
  }
}
