import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../app_config.dart';
import '../model/cover_image.dart';
import '../model/cover_key.dart';
import '../model/cover_record.dart';
import '../shared/service_info.dart';
import 'cover_store.dart';
import 'image_processing.dart';

/// A request that failed according to the v1 contract. [status] is the HTTP
/// status, [code] is the stable machine-readable error code.
class CoverException implements Exception {
  const CoverException(this.status, this.code, this.message);

  final int status;
  final String code;
  final String message;

  factory CoverException.invalidKey() => const CoverException(
    400,
    'invalid_key',
    'artist and album are both empty',
  );

  factory CoverException.invalidSize() =>
      const CoverException(400, 'invalid_size', 'size must be 200, 512 or original');

  factory CoverException.invalidImage() => const CoverException(
    415,
    'invalid_image',
    'supported image types are image/jpeg, image/png and image/webp',
  );

  factory CoverException.tooLarge(int limit) =>
      CoverException(413, 'too_large', 'image exceeds $limit bytes');

  factory CoverException.decodeFailed([String? detail]) => CoverException(
    422,
    'decode_failed',
    detail == null ? 'image could not be decoded' : 'image could not be decoded: $detail',
  );

  factory CoverException.notFound() =>
      const CoverException(404, 'not_found', 'cover not found');

  factory CoverException.internal([String message = 'internal error']) =>
      CoverException(500, 'internal', message);

  @override
  String toString() => '$code: $message';
}

/// A validated `size` query parameter.
class CoverSize {
  const CoverSize._(this.label, this.pixels);

  final String label;
  final int? pixels;

  bool get isOriginal => pixels == null;
  Object get json => isOriginal ? 'original' : pixels!;
}

class LookupResult {
  const LookupResult({
    required this.record,
    required this.size,
    required this.url,
  });

  final CoverRecord record;
  final CoverSize size;
  final String url;
}

class UploadResult {
  const UploadResult({
    required this.record,
    required this.size,
    required this.url,
    required this.created,
  });

  final CoverRecord record;
  final CoverSize size;
  final String url;

  /// True when a new image was stored (HTTP 201).
  final bool created;
}

class ResolvedImage {
  const ResolvedImage({
    required this.path,
    required this.contentType,
    required this.etag,
  });

  final String path;
  final String contentType;
  final String etag;
}

/// The product layer: normalization, deduplication, thumbnails, statistics and
/// the index/file invariants from the specification.
class CoverService {
  CoverService({
    required this.store,
    required this.config,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final CoverStore store;
  final AppConfig config;
  final DateTime Function() _now;

  final Map<String, Future<void>> _locks = <String, Future<void>>{};
  final Set<String> _allowedMime = const {
    'image/jpeg',
    'image/png',
    'image/webp',
  };

  CoverSize _size(String? raw) {
    final value = raw?.trim().toLowerCase();
    if (value == null || value.isEmpty) {
      return CoverSize._(
        '${config.thumbSizes.contains(512) ? 512 : config.defaultThumbSize}',
        config.thumbSizes.contains(512) ? 512 : config.defaultThumbSize,
      );
    }
    if (value == 'original') {
      return const CoverSize._('original', null);
    }
    final pixels = int.tryParse(value);
    if (pixels == null || !config.thumbSizes.contains(pixels)) {
      throw CoverException.invalidSize();
    }
    return CoverSize._('$pixels', pixels);
  }

  CoverKey _key(String? artist, String? album) {
    try {
      return CoverKey.parse(artist, album);
    } on InvalidKeyException {
      throw CoverException.invalidKey();
    }
  }

  /// Public URL for one stored version of [hash]. The original is addressed by
  /// its own extension; thumbnails share the `.jpg` alias.
  String urlFor(String baseUrl, String hash, CoverSize size, String originalExt) {
    final root = baseUrl.replaceAll(RegExp(r'/+$'), '');
    if (size.isOriginal) {
      return '$root/covers/$hash.$originalExt';
    }
    return '$root/covers/$hash.jpg?size=${size.label}';
  }

  LookupResult? lookup({
    required String? artist,
    required String? album,
    String? size,
    required String baseUrl,
  }) {
    final key = _key(artist, album);
    final requested = _size(size);
    store.bumpCounter('lookup');
    final record = store.findByKey(key.hash);
    if (record == null) {
      return null;
    }
    store.recordUse(key.hash);
    store.bumpCounter('hit');
    final fresh = store.findByKey(key.hash) ?? record;
    return LookupResult(
      record: fresh,
      size: requested,
      url: urlFor(baseUrl, fresh.hash, requested, fresh.originalExt),
    );
  }

  Future<UploadResult> upload({
    required String? artist,
    required String? album,
    required bool force,
    required Uint8List bytes,
    required String contentType,
    required String baseUrl,
    String? size,
  }) async {
    final key = _key(artist, album);
    final mime = contentType.split(';').first.trim().toLowerCase();
    if (!_allowedMime.contains(mime)) {
      throw CoverException.invalidImage();
    }
    if (bytes.length > config.maxUploadBytes) {
      throw CoverException.tooLarge(config.maxUploadBytes);
    }
    if (bytes.isEmpty) {
      throw CoverException.decodeFailed('empty body');
    }

    final sizes = List<int>.unmodifiable(config.thumbSizes);
    ProcessedCover processed;
    try {
      processed = await _processInIsolate(bytes, mime, sizes);
    } on ImageRejected catch (e) {
      throw CoverException.decodeFailed(
        e.message == 'image could not be decoded' ? null : e.message,
      );
    } catch (_) {
      throw CoverException.decodeFailed('image could not be processed');
    }

    final defaultSize = sizes.contains(512) ? 512 : sizes.last;
    final requested = _size(size);

    return _withKeyLock(key.hash, () async {
      final existing = store.findByKey(key.hash);
      if (existing != null && existing.hash == processed.hash) {
        store.bumpCounter('upload');
        return UploadResult(
          record: existing,
          size: requested,
          url: urlFor(baseUrl, existing.hash, requested, existing.originalExt),
          created: false,
        );
      }
      if (existing != null && !force) {
        store.bumpCounter('upload');
        return UploadResult(
          record: existing,
          size: requested,
          url: urlFor(baseUrl, existing.hash, requested, existing.originalExt),
          created: false,
        );
      }

      final sharedImage = store.rowsForHash(processed.hash).isNotEmpty;
      if (!sharedImage) {
        store.writeImage(
          hash: processed.hash,
          thumbs: processed.thumbs,
          original: processed.original,
          originalExt: processed.originalExt,
          defaultSize: defaultSize,
        );
      }

      final CoverRecord record;
      if (existing == null) {
        record = store.insertIfAbsent(
          keyHash: key.hash,
          hash: processed.hash,
          artistTag: key.artistTag,
          albumTag: key.albumTag,
          width: processed.width,
          height: processed.height,
          bytes: processed.bytes,
          originalExt: processed.originalExt,
          artistText: _label(artist),
          albumText: _label(album),
        );
      } else {
        final oldHash = existing.hash;
        record = store.replaceKey(
          keyHash: key.hash,
          hash: processed.hash,
          artistTag: key.artistTag,
          albumTag: key.albumTag,
          width: processed.width,
          height: processed.height,
          bytes: processed.bytes,
          originalExt: processed.originalExt,
          artistText: _label(artist),
          albumText: _label(album),
        );
        if (oldHash != processed.hash && store.rowsForHash(oldHash).isEmpty) {
          store.deleteFiles(oldHash);
        }
      }

      if (record.hash != processed.hash) {
        // A concurrent insert won for this key (multi-process deployments).
        store.bumpCounter('upload');
        return UploadResult(
          record: record,
          size: requested,
          url: urlFor(baseUrl, record.hash, requested, record.originalExt),
          created: false,
        );
      }

      store.bumpCounter('upload');
      store.bumpDailyUploads(_now());
      store.enforceLimit(config.maxBytes);
      return UploadResult(
        record: record,
        size: requested,
        url: urlFor(baseUrl, record.hash, requested, record.originalExt),
        created: true,
      );
    });
  }

  Future<T> _withKeyLock<T>(String key, Future<T> Function() action) {
    final previous = _locks[key] ?? Future<void>.value();
    final gate = Completer<void>();
    _locks[key] = gate.future;
    return previous.then((_) => action()).whenComplete(() {
      gate.complete();
      if (identical(_locks[key], gate.future)) {
        _locks.remove(key);
      }
    });
  }

  /// Resolves the stored file for `<hash>.<extension>` plus an optional
  /// `size` parameter.
  ///
  /// `.jpg` addresses the default thumbnail unless `size` asks for another
  /// version; the original's own extension addresses the untouched original.
  ResolvedImage? resolveImage({
    required String hash,
    required String extension,
    String? size,
  }) {
    final record = store.findByHash(hash);
    if (record == null) {
      return null;
    }
    final raw = size?.trim().toLowerCase();
    final isJpegAlias = extension == 'jpg' || extension == 'jpeg';
    final CoverSize requested;
    if (raw == null || raw.isEmpty) {
      if (isJpegAlias) {
        requested = CoverSize._('$defaultThumbSize', defaultThumbSize);
      } else if (extension == record.originalExt) {
        requested = const CoverSize._('original', null);
      } else {
        return null;
      }
    } else {
      requested = _size(raw);
      if (!requested.isOriginal && !isJpegAlias) {
        return null;
      }
    }

    final path = requested.isOriginal
        ? store.originalPath(hash, record.originalExt)
        : store.imagePath(
            hash,
            requested.pixels == defaultThumbSize ? null : requested.pixels,
          );
    final file = File(path);
    if (!file.existsSync()) {
      return null;
    }
    store.touchHash(hash);
    return ResolvedImage(
      path: path,
      contentType: requested.isOriginal
          ? contentTypeForExtension(record.originalExt)
          : 'image/jpeg',
      etag: '"$hash-${requested.label}"',
    );
  }

  int get defaultThumbSize =>
      config.thumbSizes.contains(512) ? 512 : config.defaultThumbSize;

  bool deleteCover(String hash) => store.deleteByHash(hash) > 0;

  Map<String, Object?> health() {
    final usage = store.usage();
    return {
      'ok': true,
      'version': serviceVersion,
      'covers': usage.images,
      'bytes': usage.bytes,
    };
  }

  Map<String, Object?> stats() {
    final usage = store.usage();
    return {
      'ok': true,
      'covers': usage.images,
      'bytes': usage.bytes,
      'lookup': store.counter('lookup'),
      'hit': store.counter('hit'),
      'upload': store.counter('upload'),
    };
  }

  /// Console payload: real counters plus the last [days] calendar days.
  Map<String, Object?> consoleStats({int days = 14}) {
    final usage = store.usage();
    final daily = store.dailyUploads();
    final today = DateTime.now().toUtc();
    final series = <Map<String, Object?>>[];
    for (var back = days - 1; back >= 0; back--) {
      final date = today.subtract(Duration(days: back));
      final key = '${date.year.toString().padLeft(4, '0')}-'
          '${date.month.toString().padLeft(2, '0')}-'
          '${date.day.toString().padLeft(2, '0')}';
      series.add({'day': key, 'uploads': daily[key] ?? 0});
    }
    final lookup = store.counter('lookup');
    final hit = store.counter('hit');
    return {
      'covers': usage.images,
      'keys': usage.keys,
      'bytes': usage.bytes,
      'lookup': lookup,
      'hit': hit,
      'upload': store.counter('upload'),
      'hitRate': lookup == 0 ? 0 : hit / lookup,
      'daily': series,
      'maxBytes': config.maxBytes,
      'maxUploadBytes': config.maxUploadBytes,
      'thumbSizes': config.thumbSizes,
    };
  }

  List<CoverImage> listImages({
    String? hash,
    String? artistTag,
    String? albumTag,
    int limit = 60,
    int offset = 0,
  }) => store.listImages(
    hashPrefix: _hashPrefix(hash),
    artistTag: artistTag,
    albumTag: albumTag,
    limit: limit,
    offset: offset,
  );

  int countImages({String? hash, String? artistTag, String? albumTag}) =>
      store.countImages(
        hashPrefix: _hashPrefix(hash),
        artistTag: artistTag,
        albumTag: albumTag,
      );

  /// Stable tag for a console filter value, or null when it is empty.
  String? tagFor(String? value) {
    final normalized = normalizeKeyPart(value ?? '');
    return normalized.isEmpty ? null : _tag(normalized);
  }

  List<CoverLabel> artistsFor(String hash) => store.artistsForHash(hash);

  List<CoverLabel> albumsFor(String hash) => store.albumsForHash(hash);

  /// Fills display names for keys that predate the label columns, from the
  /// upload requests still kept in the request log.
  int backfillLabels(Map<String, (String, String)> byKeyHash) =>
      store.applyLabels(byKeyHash);

  bool get needsLabelBackfill => store.hasMissingLabels();

  String? _hashPrefix(String? raw) {
    final value = raw?.trim().toLowerCase();
    if (value == null || value.isEmpty) {
      return null;
    }
    if (!RegExp(r'^[0-9a-f]+$').hasMatch(value)) {
      // A prefix that cannot match a hex hash. Returning null here would
      // silently widen the query to every cover.
      return 'not-a-hash';
    }
    return value.length > 64 ? value.substring(0, 64) : value;
  }

  /// Display text as uploaded: trimmed and collapsed, but not lower-cased.
  String _label(String? value) =>
      (value ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

  String _tag(String normalized) =>
      sha256.convert(utf8.encode(normalized)).toString();
}




/// Decodes and re-encodes off the request isolate.
///
/// Kept at top level so the isolate closure captures only the three arguments
/// and never the service (which holds a native SQLite handle).
Future<ProcessedCover> _processInIsolate(
  Uint8List bytes,
  String mime,
  List<int> sizes,
) =>
    Isolate.run(() => processCover(bytes, mime: mime, thumbSizes: sizes));
