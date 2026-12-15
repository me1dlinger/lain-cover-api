import 'package:test/test.dart';

import 'package:lain_cover_api/model/cover_key.dart';

void main() {
  group('normalizeKeyPart', () {
    test('trims and folds internal whitespace', () {
      expect(normalizeKeyPart('  Daft   Punk  '), 'daft punk');
      expect(normalizeKeyPart('A\tB\nC'), 'a b c');
    });

    test('lowercases without locale rules', () {
      expect(normalizeKeyPart('DISCOVERY'), 'discovery');
      expect(normalizeKeyPart('İstanbul'), 'istanbul');
    });

    test('applies Unicode NFC', () {
      const decomposed = 'Cafe\u0301';
      expect(normalizeKeyPart(decomposed), 'café');
      expect(normalizeKeyPart('Café'), 'café');
    });

    test('removes zero-width characters', () {
      expect(normalizeKeyPart('A\u200BB\u200CC\u200DD\uFEFFE'), 'abcde');
    });

    test('leaves non-latin scripts intact', () {
      expect(normalizeKeyPart('  周杰伦  '), '周杰伦');
      expect(normalizeKeyPart('宇多田ヒカル'), '宇多田ヒカル');
    });
  });

  group('CoverKey', () {
    test('builds artist|album and normalizes both halves', () {
      final key = CoverKey.parse('  Daft  Punk ', ' Discovery ');
      expect(key.artist, 'daft punk');
      expect(key.album, 'discovery');
      expect(key.value, 'daft punk|discovery');
    });

    test('an empty album degrades to artist|', () {
      final key = CoverKey.parse('Daft Punk', '   ');
      expect(key.value, 'daft punk|');
    });

    test('an empty artist keeps the leading bar', () {
      final key = CoverKey.parse('', 'Discovery');
      expect(key.value, '|discovery');
    });

    test('both halves empty throws invalid_key', () {
      expect(
        () => CoverKey.parse('  ', '\u200B'),
        throwsA(isA<InvalidKeyException>()),
      );
    });

    test('hashes are stable and normalization-insensitive', () {
      final a = CoverKey.parse('Daft Punk', 'Discovery');
      final b = CoverKey.parse('  DAFT   PUNK ', 'discovery');
      expect(a.hash, b.hash);
      expect(a.hash, hasLength(64));
      expect(a.hash, matches(RegExp(r'^[0-9a-f]{64}$')));
    });

    test('artist and album are not interchangeable', () {
      final ab = CoverKey.parse('A', 'B');
      final ba = CoverKey.parse('B', 'A');
      expect(ab.hash, isNot(ba.hash));
    });

    test('tags are opaque and differ from the key hash', () {
      final key = CoverKey.parse('Daft Punk', 'Discovery');
      expect(key.artistTag, hasLength(64));
      expect(key.albumTag, hasLength(64));
      expect(key.artistTag, isNot(key.hash));
      expect(key.artistTag, isNot(key.albumTag));
    });
  });

  test('keyHashFor matches CoverKey.hash', () {
    expect(
      keyHashFor('Daft Punk', 'Discovery'),
      CoverKey.parse('Daft Punk', 'Discovery').hash,
    );
  });
}
