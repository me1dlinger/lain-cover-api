import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';

import 'package:lain_cover_api/model/cover_key.dart';
import 'package:lain_cover_api/model/cover_record.dart';
import 'package:lain_cover_api/service/cover_store.dart';

void main() {
  late Directory directory;
  late CoverStore store;

  Future<void> open() async {
    directory = await Directory.systemTemp.createTemp('lain-cover-store-');
    store = CoverStore(directory: directory);
    await store.open();
  }

  setUp(open);

  tearDown(() async {
    store.close();
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // Cleanup is best effort.
    }
  });

  void write(String hash) {
    store.writeImage(
      hash: hash,
      thumbs: {
        200: Uint8List.fromList([1, 2, 3]),
        512: Uint8List.fromList([1, 2, 3, 4]),
      },
      original: Uint8List.fromList([1, 2, 3, 4, 5]),
      originalExt: 'jpg',
      defaultSize: 512,
    );
  }

  CoverRecord insert(CoverKey key, String hash, {int bytes = 100}) {
    write(hash);
    return store.insertIfAbsent(
      keyHash: key.hash,
      hash: hash,
      artistTag: key.artistTag,
      albumTag: key.albumTag,
      width: 600,
      height: 600,
      bytes: bytes,
      originalExt: 'jpg',
    );
  }

  test('keeps one file set per hash and reports distinct usage', () {
    final a = CoverKey.parse('Artist A', 'Album');
    final b = CoverKey.parse('Artist B', 'Album');
    final hash = 'a' * 64;
    insert(a, hash);
    insert(b, hash);

    final usage = store.usage();
    expect(usage.keys, 2);
    expect(usage.images, 1);
    expect(usage.bytes, 100);
    expect(File(store.imagePath(hash, 200)).existsSync(), true);
    expect(File(store.originalPath(hash, 'jpg')).existsSync(), true);
  });

  test('evicts the least recently used key when over the limit', () async {
    final a = CoverKey.parse('Artist A', 'Album');
    final b = CoverKey.parse('Artist B', 'Album');
    insert(a, 'a' * 64);
    store.recordUse(a.hash);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    insert(b, 'b' * 64);

    store.enforceLimit(100);
    expect(store.findByKey(a.hash), isNull);
    expect(store.findByKey(b.hash), isNotNull);
    expect(File(store.imagePath('a' * 64, 200)).existsSync(), false);
    expect(File(store.imagePath('b' * 64, 200)).existsSync(), true);
  });

  test('drops rows whose files disappeared and reopens cleanly', () async {
    final key = CoverKey.parse('Artist', 'Album');
    insert(key, 'c' * 64);
    File(store.imagePath('c' * 64, null)).deleteSync();

    store.close();
    await store.open();
    expect(store.findByKey(key.hash), isNull);
    expect(store.usage().keys, 0);
  });

  test('a missing key hash prefix does not widen the query', () {
    final key = CoverKey.parse('Artist', 'Album');
    insert(key, 'd' * 64);
    expect(store.list(hashPrefix: 'e' * 64, limit: 10), isEmpty);
    expect(store.list(hashPrefix: 'd' * 4, limit: 10), hasLength(1));
  });

  test('a non-hex prefix matches nothing', () {
    final key = CoverKey.parse('Artist', 'Album');
    insert(key, 'e' * 64);
    expect(store.list(hashPrefix: 'not-a-hash', limit: 10), isEmpty);
  });
}
