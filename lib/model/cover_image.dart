/// One image in the console, grouped by content hash.
///
/// A single uploaded image can be reachable through several `artist|album`
/// keys; the console shows it once and lists every artist and album that
/// points at it.
class CoverImage {
  const CoverImage({
    required this.hash,
    required this.width,
    required this.height,
    required this.bytes,
    required this.hits,
    required this.keys,
    required this.originalExt,
    required this.createdAt,
    required this.updatedAt,
    required this.usedAt,
  });

  final String hash;
  final int width;
  final int height;
  final int bytes;
  final int hits;

  /// Number of `artist|album` keys that resolve to this image.
  final int keys;
  final String originalExt;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime usedAt;

  factory CoverImage.fromRow(Map<String, Object?> row) {
    DateTime parse(Object? value) =>
        DateTime.tryParse(value as String? ?? '')?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    return CoverImage(
      hash: row['hash'] as String,
      width: row['width'] as int? ?? 0,
      height: row['height'] as int? ?? 0,
      bytes: row['bytes'] as int? ?? 0,
      hits: row['hits'] as int? ?? 0,
      keys: row['key_count'] as int? ?? 1,
      originalExt: row['original_ext'] as String? ?? 'jpg',
      createdAt: parse(row['created_at']),
      updatedAt: parse(row['updated_at']),
      usedAt: parse(row['used_at']),
    );
  }
}

/// An artist or album name attached to an image, with its stable tag.
class CoverLabel {
  const CoverLabel({required this.name, required this.tag});

  /// Display text as it was uploaded; empty for rows stored before labels.
  final String name;

  /// SHA-256 tag the console filters by.
  final String tag;

  Map<String, Object?> toJson() => {'name': name, 'tag': tag};

  /// Falls back to a short tag when the display text is missing.
  String get display => name.isEmpty ? '#${tag.substring(0, 8)}' : name;
}
