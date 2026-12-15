import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

/// A normalized `artist + album` pair.
///
/// The same rules are documented in `docs/lain-cover-api.md` §3 and must be
/// reproduced by clients: NFC, zero-width removal, whitespace collapsed and
/// trimmed, lowercase without locale rules. Only the SHA-256 of the joined key
/// is stored, never the plain text.
class CoverKey {
  CoverKey._(this.artist, this.album);

  /// Normalizes both halves. Throws [InvalidKeyException] when both are empty.
  factory CoverKey.parse(String? artist, String? album) {
    final normalizedArtist = normalizeKeyPart(artist ?? '');
    final normalizedAlbum = normalizeKeyPart(album ?? '');
    if (normalizedArtist.isEmpty && normalizedAlbum.isEmpty) {
      throw const InvalidKeyException();
    }
    return CoverKey._(normalizedArtist, normalizedAlbum);
  }

  final String artist;
  final String album;

  String get value => '$artist|$album';
  String get hash => sha256.convert(utf8.encode(value)).toString();

  /// Stable tags that let the console search by artist or album without the
  /// index ever holding plain text.
  String get artistTag => sha256.convert(utf8.encode(artist)).toString();
  String get albumTag => sha256.convert(utf8.encode(album)).toString();

  @override
  String toString() => value;
}

class InvalidKeyException implements Exception {
  const InvalidKeyException([this.message = 'artist and album are both empty']);

  final String message;

  @override
  String toString() => message;
}

/// The normalization pipeline from the specification, in order.
String normalizeKeyPart(String input) {
  var value = unorm.nfc(input);
  value = value.replaceAll(RegExp(r'[\u200B\u200C\u200D\uFEFF]'), '');
  value = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  value = value.toLowerCase();
  return value;
}

/// SHA-256 of `artist|album` after normalization.
String keyHashFor(String artist, String album) =>
    CoverKey.parse(artist, album).hash;
