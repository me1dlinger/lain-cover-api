import 'dart:ffi';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/open.dart' as sqlite_open;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'package:lain_cover_api/service/cover_store.dart';

/// An index written by 1.0.1 has no display-name columns. Opening it must add
/// them before the first query runs, otherwise startup crashes on a database
/// that was created by the previous release.
void main() {
  test('opening an index from 1.0.1 adds the label columns', () async {
    final directory = await Directory.systemTemp.createTemp('cover-migrate');
    addTearDown(() => directory.delete(recursive: true));

    sqlite_open.open.overrideFor(sqlite_open.OperatingSystem.linux, () {
      try {
        return DynamicLibrary.open('libsqlite3.so');
      } catch (_) {
        return DynamicLibrary.open('libsqlite3.so.0');
      }
    });
    final legacy = sqlite3.open(p.join(directory.path, 'index.sqlite'));
    legacy.execute('''
      CREATE TABLE covers (
        key_hash TEXT PRIMARY KEY,
        hash TEXT NOT NULL,
        artist_tag TEXT NOT NULL DEFAULT '',
        album_tag TEXT NOT NULL DEFAULT '',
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
    const hash = 'b8af7a44cb0b8f0d9c1d0d5d4b6b2f1a0e9d8c7b6a5f4e3d2c1b0a9f8e7d6c5b';
    legacy.execute(
      'INSERT INTO covers (key_hash, hash, artist_tag, album_tag, width, height, '
      'bytes, hits, created_at, updated_at, used_at) '
      "VALUES (?, ?, 'artist-tag', 'album-tag', 600, 400, 1618, 3, "
      "'2026-01-01T00:00:00.000Z', '2026-01-01T00:00:00.000Z', "
      "'2026-01-01T00:00:00.000Z')",
      ['key-hash', hash],
    );
    legacy.dispose();

    final alias = File(
      p.join(directory.path, 'covers', hash.substring(0, 2), '$hash.jpg'),
    );
    alias.parent.createSync(recursive: true);
    alias.writeAsBytesSync(const [0xFF, 0xD8, 0xFF, 0xD9]);

    final store = CoverStore(directory: directory);
    await store.open();
    addTearDown(store.close);

    expect(store.hasMissingLabels(), isTrue);
    final images = store.listImages(limit: 10);
    expect(images, hasLength(1));
    expect(images.single.keys, 1);
    expect(store.artistsForHash(hash).single.name, isEmpty);

    final changed = store.applyLabels({
      'key-hash': ('Ayato', 'Lullaby'),
    });
    expect(changed, 1);
    expect(store.hasMissingLabels(), isFalse);

    final labels = store.artistsForHash(hash);
    expect(labels.single.name, 'Ayato');
    expect(labels.single.tag, 'artist-tag');
    expect(store.albumsForHash(hash).single.name, 'Lullaby');

    final reopened = CoverStore(directory: directory);
    await reopened.open();
    addTearDown(reopened.close);
    expect(reopened.artistsForHash(hash).single.name, 'Ayato');
  });
}
