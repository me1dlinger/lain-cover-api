import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;

/// A cover that has been validated, stripped of metadata and thumbnailed.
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

  /// Pixel size of the source, with EXIF orientation already applied to the
  /// reported numbers.
  final int width;
  final int height;

  /// Requested edge length to encoded JPEG bytes. Thumbnails keep the source
  /// aspect ratio and are never cropped.
  final Map<int, Uint8List> thumbs;

  /// The uploaded bytes with metadata segments removed. Pixel data is copied
  /// unchanged, so the stored original keeps its resolution and quality.
  final Uint8List original;

  /// Extension of [original]: `jpg`, `png` or `webp`.
  final String originalExt;

  /// SHA-256 of [original]. This is the public, immutable cover id.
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

/// Validates [bytes], encodes every requested thumbnail and returns the
/// metadata-free original.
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

  final sizes = thumbSizes.toSet().toList()..sort();
  if (sizes.isEmpty) {
    sizes.addAll(const [200, 512]);
  }
  final thumbs = <int, Uint8List>{};
  for (final size in sizes) {
    final scaled = _fitWithin(decoded, size);
    thumbs[size] = img.encodeJpg(scaled, quality: 88);
  }

  final original = stripMetadata(bytes, mime);
  final ext = switch (mime) {
    'image/png' => 'png',
    'image/webp' => 'webp',
    _ => 'jpg',
  };

  final byteCount =
      thumbs.values.fold<int>(0, (sum, data) => sum + data.length) +
      original.length;

  return ProcessedCover(
    width: width,
    height: height,
    thumbs: thumbs,
    original: original,
    originalExt: ext,
    hash: sha256.convert(original).toString(),
    bytes: byteCount,
  );
}

/// Scales [source] so its longer edge is [edge], keeping the aspect ratio. A
/// source smaller than [edge] is returned untouched: thumbnails never upscale.
img.Image _fitWithin(img.Image source, int edge) {
  final longest = math.max(source.width, source.height);
  if (longest <= edge) {
    return source;
  }
  final scale = edge / longest;
  final width = math.max(1, (source.width * scale).round());
  final height = math.max(1, (source.height * scale).round());
  return img.copyResize(
    source,
    width: width,
    height: height,
    interpolation: img.Interpolation.average,
  );
}

/// Removes metadata containers from [bytes] without touching pixel data.
///
/// JPEG loses EXIF/XMP, ICC, IPTC and comment segments; a non-trivial EXIF
/// orientation is preserved on its own so viewers still rotate the image.
/// PNG loses text/time/EXIF/ICC chunks. WebP loses its EXIF, XMP and ICC
/// chunks and clears the matching VP8X feature bits.
Uint8List stripMetadata(Uint8List bytes, String mime) => switch (mime) {
  'image/png' => _stripPng(bytes),
  'image/webp' => _stripWebp(bytes),
  _ => _stripJpeg(bytes),
};

/// Content type served for a stored original extension.
String contentTypeForExtension(String extension) => switch (extension) {
  'png' => 'image/png',
  'webp' => 'image/webp',
  _ => 'image/jpeg',
};

// --------------------------------------------------------------------- JPEG

const int _jpegSoi = 0xd8;
const int _jpegEoi = 0xd9;
const int _jpegSos = 0xda;

Uint8List _stripJpeg(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xff || bytes[1] != _jpegSoi) {
    return bytes;
  }
  final out = BytesBuilder(copy: true);
  out.addByte(0xff);
  out.addByte(_jpegSoi);
  var pos = 2;
  while (pos + 1 < bytes.length) {
    if (bytes[pos] != 0xff) {
      // Not a marker: keep whatever is left untouched.
      out.add(bytes.sublist(pos));
      return out.toBytes();
    }
    var marker = bytes[pos + 1];
    while (marker == 0xff && pos + 2 < bytes.length) {
      pos++;
      marker = bytes[pos + 1];
    }
    if (marker == _jpegEoi) {
      out.addByte(0xff);
      out.addByte(_jpegEoi);
      return out.toBytes();
    }
    if (marker == _jpegSos) {
      out.add(bytes.sublist(pos));
      return out.toBytes();
    }
    if (marker == 0x01 || (marker >= 0xd0 && marker <= 0xd7)) {
      out.addByte(0xff);
      out.addByte(marker);
      pos += 2;
      continue;
    }
    if (pos + 3 >= bytes.length) {
      out.add(bytes.sublist(pos));
      return out.toBytes();
    }
    final length = (bytes[pos + 2] << 8) | bytes[pos + 3];
    if (length < 2 || pos + 2 + length > bytes.length) {
      out.add(bytes.sublist(pos));
      return out.toBytes();
    }
    final segment = bytes.sublist(pos, pos + 2 + length);
    final keep = switch (marker) {
      0xe1 => _jpegExifSegment(segment),
      0xe2 || 0xed || 0xfe => null,
      _ => segment,
    };
    if (keep != null) {
      out.add(keep);
    }
    pos += 2 + length;
  }
  return out.toBytes();
}

/// Returns the APP1 segment to keep, or null when the segment holds XMP,
/// thumbnail previews or EXIF with nothing but a default orientation.
Uint8List? _jpegExifSegment(Uint8List segment) {
  const exifHeader = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00]; // "Exif\0\0"
  if (segment.length < 10) {
    return null;
  }
  for (var i = 0; i < exifHeader.length; i++) {
    if (segment[4 + i] != exifHeader[i]) {
      return null;
    }
  }
  final orientation = _exifOrientation(segment.sublist(10));
  if (orientation == null || orientation == 1) {
    return null;
  }
  return _minimalExif(orientation);
}

int? _exifOrientation(Uint8List tiff) {
  if (tiff.length < 8) {
    return null;
  }
  final little = tiff[0] == 0x49 && tiff[1] == 0x49;
  final big = tiff[0] == 0x4d && tiff[1] == 0x4d;
  if (!little && !big) {
    return null;
  }
  int u16(int at) =>
      little ? tiff[at] | (tiff[at + 1] << 8) : (tiff[at] << 8) | tiff[at + 1];
  int u32(int at) => little
      ? tiff[at] | (tiff[at + 1] << 8) | (tiff[at + 2] << 16) | (tiff[at + 3] << 24)
      : (tiff[at] << 24) | (tiff[at + 1] << 16) | (tiff[at + 2] << 8) | tiff[at + 3];
  if (u16(2) != 0x2a) {
    return null;
  }
  final ifd = u32(4);
  if (ifd + 2 > tiff.length) {
    return null;
  }
  final count = u16(ifd);
  for (var i = 0; i < count; i++) {
    final entry = ifd + 2 + i * 12;
    if (entry + 12 > tiff.length) {
      return null;
    }
    if (u16(entry) != 0x0112) {
      continue;
    }
    final value = u16(entry + 8);
    return value >= 1 && value <= 8 ? value : null;
  }
  return null;
}

/// Builds a minimal little-endian TIFF block holding only the orientation tag.
Uint8List _minimalExif(int orientation) {
  final out = BytesBuilder(copy: true);
  out.add(const [0xff, 0xe1, 0x00, 0x22]); // APP1, length 34
  out.add(const [0x45, 0x78, 0x69, 0x66, 0x00, 0x00]); // Exif\0\0
  out.add(const [0x49, 0x49, 0x2a, 0x00, 0x08, 0x00, 0x00, 0x00]); // TIFF header
  out.add(const [0x01, 0x00]); // one IFD entry
  out.add(const [0x12, 0x01, 0x03, 0x00]); // tag 0x0112, SHORT
  out.add(const [0x01, 0x00, 0x00, 0x00]); // count 1
  out.add([orientation, 0x00, 0x00, 0x00]); // value + padding
  out.add(const [0x00, 0x00, 0x00, 0x00]); // no next IFD
  return out.toBytes();
}

// ---------------------------------------------------------------------- PNG

const List<String> _pngDropChunks = [
  'eXIf',
  'tEXt',
  'zTXt',
  'iTXt',
  'tIME',
  'iCCP',
  'caNv',
];

Uint8List _stripPng(Uint8List bytes) {
  const signature = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
  if (bytes.length < 8) {
    return bytes;
  }
  for (var i = 0; i < signature.length; i++) {
    if (bytes[i] != signature[i]) {
      return bytes;
    }
  }
  final out = BytesBuilder(copy: true);
  out.add(signature);
  var pos = 8;
  while (pos + 12 <= bytes.length) {
    final length =
        (bytes[pos] << 24) |
        (bytes[pos + 1] << 16) |
        (bytes[pos + 2] << 8) |
        bytes[pos + 3];
    if (length < 0 || pos + 12 + length > bytes.length) {
      break;
    }
    final type = String.fromCharCodes(bytes.sublist(pos + 4, pos + 8));
    final end = pos + 12 + length;
    if (!_pngDropChunks.contains(type)) {
      out.add(bytes.sublist(pos, end));
    }
    pos = end;
    if (type == 'IEND') {
      break;
    }
  }
  return out.toBytes();
}

// --------------------------------------------------------------------- WebP

Uint8List _stripWebp(Uint8List bytes) {
  if (bytes.length < 12) {
    return bytes;
  }
  bool tag(int at, String value) {
    for (var i = 0; i < value.length; i++) {
      if (bytes[at + i] != value.codeUnitAt(i)) {
        return false;
      }
    }
    return true;
  }

  if (!tag(0, 'RIFF') || !tag(8, 'WEBP')) {
    return bytes;
  }
  final body = BytesBuilder(copy: true);
  body.add(const [0x57, 0x45, 0x42, 0x50]); // WEBP
  var pos = 12;
  while (pos + 8 <= bytes.length) {
    final fourcc = String.fromCharCodes(bytes.sublist(pos, pos + 4));
    final length =
        bytes[pos + 4] |
        (bytes[pos + 5] << 8) |
        (bytes[pos + 6] << 16) |
        (bytes[pos + 7] << 24);
    final end = pos + 8 + length;
    if (length < 0 || end > bytes.length) {
      break;
    }
    if (fourcc != 'EXIF' && fourcc != 'XMP ' && fourcc != 'ICCP') {
      if (fourcc == 'VP8X' && length >= 1) {
        final chunk = bytes.sublist(pos, end);
        chunk[8] &= ~(0x02 | 0x10 | 0x20); // ICC, EXIF, XMP flags
        body.add(chunk);
      } else {
        body.add(bytes.sublist(pos, end));
      }
      if (end.isOdd) {
        body.addByte(0);
      }
    }
    pos = end + (length.isOdd ? 1 : 0);
  }
  final payload = body.toBytes();
  final out = BytesBuilder(copy: true);
  out.add(const [0x52, 0x49, 0x46, 0x46]); // RIFF
  final size = payload.length; // WEBP tag + chunks
  out.add([
    size & 0xff,
    (size >> 8) & 0xff,
    (size >> 16) & 0xff,
    (size >> 24) & 0xff,
  ]);
  out.add(payload);
  return out.toBytes();
}
