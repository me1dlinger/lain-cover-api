import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;

/// A cover that has been decoded, re-encoded and stripped of metadata.
///
/// All values are plain sendable objects so the whole conversion can run in a
/// short-lived isolate and never block shelf's event loop.
class ProcessedCover {
  const ProcessedCover({
    required this.width,
    required this.height,
    required this.thumbs,
    required this.original,
    required this.originalExt,
    required this.hash,
    required this.bytes,
  });

  /// Pixel size of the uploaded image after EXIF orientation is baked in.
  final int width;
  final int height;

  /// Requested edge length to encoded JPEG bytes.
  final Map<int, Uint8List> thumbs;

  /// The full-resolution image, re-encoded so EXIF/GPS/ICC payloads are gone.
  final Uint8List original;

  /// Extension of [original]: `jpg` or `png`.
  final String originalExt;

  /// SHA-256 of the default thumbnail. This is the public, immutable cover id.
  final String hash;

  /// Bytes the stored image occupies (thumbs + original).
  final int bytes;

  Uint8List get defaultThumb => thumbs[512] ?? thumbs.values.last;
}

/// Raised when bytes cannot be turned into a safe cover.
class ImageRejected implements Exception {
  const ImageRejected(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Decodes [bytes], bakes orientation, crops to a square and encodes every
/// requested thumbnail plus a metadata-free original.
///
/// Runs off the request path via `Isolate.run`. Throws [ImageRejected] for
/// undecodable input, a declared/actual format mismatch, or an image whose
/// pixel count exceeds [maxPixels].
ProcessedCover processCover(
  Uint8List bytes, {
  required String mime,
  required List<int> thumbSizes,
  int maxPixels = 60000000,
}) {
  img.Decoder.defaultMaxPixels = maxPixels;

  final decoder = img.findDecoderForData(bytes);
  if (decoder == null) {
    throw const ImageRejected('image could not be decoded');
  }
  final expected = switch (mime) {
    'image/jpeg' => img.ImageFormat.jpg,
    'image/png' => img.ImageFormat.png,
    'image/webp' => img.ImageFormat.webp,
    _ => null,
  };
  if (expected == null || decoder.format != expected) {
    throw const ImageRejected('image does not match its declared type');
  }

  img.Image decoded;
  try {
    final result = decoder.decode(bytes);
    if (result == null) {
      throw const ImageRejected('image could not be decoded');
    }
    decoded = img.bakeOrientation(result);
  } on ImageRejected {
    rethrow;
  } catch (_) {
    throw const ImageRejected('image could not be decoded');
  }

  final width = decoded.width;
  final height = decoded.height;
  if (width < 8 || height < 8) {
    throw const ImageRejected('image is too small');
  }
  if (width * height > maxPixels) {
    throw const ImageRejected('image is too large to decode safely');
  }

  final side = width < height ? width : height;
  final square = img.copyCrop(
    decoded,
    x: (width - side) ~/ 2,
    y: (height - side) ~/ 2,
    width: side,
    height: side,
  );

  final sizes = thumbSizes.toSet().toList()..sort();
  if (sizes.isEmpty) {
    sizes.addAll(const [200, 512]);
  }
  final thumbs = <int, Uint8List>{};
  for (final size in sizes) {
    final resized = img.copyResize(
      square,
      width: size,
      height: size,
      interpolation: img.Interpolation.cubic,
      linearBlend: true,
    );
    thumbs[size] = img.encodeJpg(resized, quality: 88);
  }

  final original = mime == 'image/jpeg'
      ? img.encodeJpg(decoded, quality: 92)
      : img.encodePng(decoded, level: 6);
  // WebP has no encoder in package:image; its decoded pixels are stored as a
  // PNG so the served "original" carries no EXIF/XMP payload either.
  final originalExt = mime == 'image/jpeg' ? 'jpg' : 'png';

  final defaultThumb = thumbs[512] ?? thumbs[sizes.last]!;
  final hash = sha256.convert(defaultThumb).toString();
  final byteCount =
      thumbs.values.fold<int>(0, (sum, data) => sum + data.length) +
      original.length;

  return ProcessedCover(
    width: width,
    height: height,
    thumbs: thumbs,
    original: original,
    originalExt: originalExt,
    hash: hash,
    bytes: byteCount,
  );
}

/// Content type served for a stored original extension.
String contentTypeForExtension(String extension) => switch (extension) {
  'png' => 'image/png',
  'webp' => 'image/webp',
  _ => 'image/jpeg',
};
