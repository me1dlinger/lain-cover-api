import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:test/test.dart';

import 'package:lain_cover_api/service/image_processing.dart';

Uint8List _png({int width = 600, int height = 400}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(24, 32, 48));
  return Uint8List.fromList(img.encodePng(image));
}

Uint8List _jpeg({int width = 600, int height = 400}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(90, 60, 40));
  return Uint8List.fromList(img.encodeJpg(image));
}

/// Inserts an APP1 EXIF segment carrying [orientation] right after the SOI.
Uint8List _withExif(Uint8List jpeg, {int orientation = 6, String trailing = 'GPSDATA'}) {
  final tiff = BytesBuilder(copy: true)
    ..add(const [0x49, 0x49, 0x2a, 0x00, 0x08, 0x00, 0x00, 0x00])
    ..add(const [0x01, 0x00])
    ..add(const [0x12, 0x01, 0x03, 0x00])
    ..add(const [0x01, 0x00, 0x00, 0x00])
    ..add([orientation, 0x00, 0x00, 0x00])
    ..add(const [0x00, 0x00, 0x00, 0x00])
    ..add(trailing.codeUnits);
  final body = BytesBuilder(copy: true)
    ..add([0x45, 0x78, 0x69, 0x66, 0x00, 0x00]) // Exif\0\0
    ..add(tiff.toBytes());
  final payload = body.toBytes();
  final length = payload.length + 2;
  final segment = BytesBuilder(copy: true)
    ..add([0xff, 0xe1, (length >> 8) & 0xff, length & 0xff])
    ..add(payload);
  return Uint8List.fromList(
    Uint8List.fromList([0xff, 0xd8, ...segment.toBytes(), ...jpeg.sublist(2)]),
  );
}

int _crc32(List<int> data) {
  var crc = 0xffffffff;
  for (final byte in data) {
    crc ^= byte;
    for (var bit = 0; bit < 8; bit++) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
    }
  }
  return crc ^ 0xffffffff;
}

bool _contains(Uint8List haystack, String needle) {
  final bytes = needle.codeUnits;
  for (var i = 0; i + bytes.length <= haystack.length; i++) {
    var hit = true;
    for (var j = 0; j < bytes.length; j++) {
      if (haystack[i + j] != bytes[j]) {
        hit = false;
        break;
      }
    }
    if (hit) {
      return true;
    }
  }
  return false;
}

void main() {
  group('stripMetadata', () {
    test('removes the PNG text chunks and keeps the pixel data', () {
      final png = _png();
      final text = BytesBuilder(copy: true)
        ..add('tEXt'.codeUnits)
        ..add('Comment\u0000secret'.codeUnits);
      final textChunk = text.toBytes();
      final crc = _crc32(textChunk);
      final dataLength = textChunk.length - 4; // minus the chunk type
      final withText = BytesBuilder(copy: true)
        ..add(png.sublist(0, 8))
        ..add([
          (dataLength >> 24) & 0xff,
          (dataLength >> 16) & 0xff,
          (dataLength >> 8) & 0xff,
          dataLength & 0xff,
        ])
        ..add(textChunk)
        ..add([(crc >> 24) & 0xff, (crc >> 16) & 0xff, (crc >> 8) & 0xff, crc & 0xff])
        ..add(png.sublist(8));
      final source = withText.toBytes();
      expect(_contains(source, 'secret'), isTrue);

      final stripped = stripMetadata(Uint8List.fromList(source), 'image/png');
      expect(_contains(stripped, 'secret'), isFalse);
      expect(stripped.length, lessThan(source.length));

      final decoded = img.decodePng(stripped);
      expect(decoded, isNotNull);
      expect(decoded!.width, 600);
      expect(decoded.height, 400);
    });

    test('keeps a non-default EXIF orientation and drops the rest', () {
      final source = _withExif(_jpeg());
      expect(_contains(source, 'GPSDATA'), isTrue);

      final stripped = stripMetadata(source, 'image/jpeg');
      expect(_contains(stripped, 'Exif'), isTrue);
      expect(_contains(stripped, 'GPSDATA'), isFalse);

      final decoded = img.decodeJpg(stripped);
      expect(decoded, isNotNull);
      // The retained orientation rotates the reported pixel box.
      expect(decoded!.width * decoded.height, 600 * 400);
    });

    test('drops the EXIF segment when the orientation is the default', () {
      final source = _withExif(_jpeg(), orientation: 1);
      final stripped = stripMetadata(source, 'image/jpeg');
      expect(_contains(stripped, 'Exif'), isFalse);
      expect(_contains(stripped, 'GPSDATA'), isFalse);
      expect(img.decodeJpg(stripped), isNotNull);
    });

    test('strips WebP metadata chunks and fixes the RIFF size', () {
      final exif = BytesBuilder(copy: true)
        ..add('EXIF'.codeUnits)
        ..add(const [0x04, 0x00, 0x00, 0x00])
        ..add('ABCD'.codeUnits);
      final vp8 = BytesBuilder(copy: true)
        ..add('VP8 '.codeUnits)
        ..add(const [0x02, 0x00, 0x00, 0x00])
        ..add(const [0x01, 0x02]);
      final payload = BytesBuilder(copy: true)
        ..add('WEBP'.codeUnits)
        ..add(vp8.toBytes())
        ..add(exif.toBytes());
      final body = payload.toBytes();
      final riff = BytesBuilder(copy: true)
        ..add('RIFF'.codeUnits)
        ..add([
          (body.length - 4) & 0xff,
          ((body.length - 4) >> 8) & 0xff,
          ((body.length - 4) >> 16) & 0xff,
          ((body.length - 4) >> 24) & 0xff,
        ])
        ..add(body);

      final stripped = stripMetadata(riff.toBytes(), 'image/webp');
      expect(_contains(stripped, 'EXIF'), isFalse);
      expect(_contains(stripped, 'ABCD'), isFalse);
      expect(_contains(stripped, 'WEBP'), isTrue);
      final declared =
          stripped[4] |
          (stripped[5] << 8) |
          (stripped[6] << 16) |
          (stripped[7] << 24);
      expect(declared, stripped.length - 8);
    });
  });

  group('processCover', () {
    test('stores the untouched original and aspect-preserving thumbnails', () {
      final source = _png();
      final processed = processCover(
        source,
        mime: 'image/png',
        thumbSizes: const [200, 512],
      );

      expect(processed.originalExt, 'png');
      expect(processed.width, 600);
      expect(processed.height, 400);
      expect(processed.hash, sha256.convert(processed.original).toString());
      expect(processed.original.length, source.length);

      final original = img.decodePng(processed.original);
      expect(original, isNotNull);
      expect(original!.width, 600);
      expect(original.height, 400);

      final big = img.decodeJpg(processed.thumbs[512]!);
      expect(big, isNotNull);
      expect(big!.width, 512);
      expect(big.height, closeTo(341, 2));
      expect(big.width / big.height, closeTo(1.5, 0.02));

      final small = img.decodeJpg(processed.thumbs[200]!);
      expect(small, isNotNull);
      expect(small!.width, 200);
      expect(small.height, closeTo(133, 2));

      final total =
          processed.thumbs.values.fold<int>(0, (sum, v) => sum + v.length) +
          processed.original.length;
      expect(processed.bytes, total);
    });

    test('keeps a JPEG original as JPEG and never upscales thumbnails', () {
      final source = _jpeg(width: 300, height: 300);
      final processed = processCover(
        source,
        mime: 'image/jpeg',
        thumbSizes: const [200, 512],
      );
      expect(processed.originalExt, 'jpg');
      expect(processed.original.sublist(0, 2), [0xff, 0xd8]);
      // The 512 slot keeps the 300 px source instead of enlarging it.
      final thumb = img.decodeJpg(processed.thumbs[512]!);
      expect(thumb!.width, 300);
    });

    test('rejects a format that does not match the declared type', () {
      expect(
        () => processCover(_png(), mime: 'image/jpeg', thumbSizes: const [200]),
        throwsA(isA<ImageRejected>()),
      );
    });
  });
}
