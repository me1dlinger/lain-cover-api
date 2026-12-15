/// One row of the cover index: a key, the image it resolves to, and enough
/// metadata for the API, the console and LRU eviction.
class CoverRecord {
  const CoverRecord({
    required this.keyHash,
    required this.hash,
    required this.artistTag,
    required this.albumTag,
    required this.width,
    required this.height,
    required this.bytes,
    required this.hits,
    required this.createdAt,
    required this.updatedAt,
    required this.usedAt,
    required this.originalExt,
  });

  final String keyHash;
  final String hash;
  final String artistTag;
  final String albumTag;
  final int width;
  final int height;

  /// Bytes occupied by this image on disk (original + generated thumbnails).
  final int bytes;
  final int hits;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime usedAt;

  /// `jpg`, `png` or `webp` for the original file.
  final String originalExt;

  factory CoverRecord.fromRow(Map<String, Object?> row) {
    DateTime parse(Object? value) =>
        DateTime.tryParse(value as String? ?? '')?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    return CoverRecord(
      keyHash: row['key_hash'] as String,
      hash: row['hash'] as String,
      artistTag: row['artist_tag'] as String? ?? '',
      albumTag: row['album_tag'] as String? ?? '',
      width: row['width'] as int? ?? 0,
      height: row['height'] as int? ?? 0,
      bytes: row['bytes'] as int? ?? 0,
      hits: row['hits'] as int? ?? 0,
      createdAt: parse(row['created_at']),
      updatedAt: parse(row['updated_at']),
      usedAt: parse(row['used_at']),
      originalExt: row['original_ext'] as String? ?? 'jpg',
    );
  }

  CoverRecord copyWith({int? hits, DateTime? usedAt, DateTime? updatedAt}) =>
      CoverRecord(
        keyHash: keyHash,
        hash: hash,
        artistTag: artistTag,
        albumTag: albumTag,
        width: width,
        height: height,
        bytes: bytes,
        hits: hits ?? this.hits,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        usedAt: usedAt ?? this.usedAt,
        originalExt: originalExt,
      );
}
