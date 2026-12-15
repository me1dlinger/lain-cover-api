import 'dart:io';

import 'package:image/image.dart' as img;

/// Generates a deterministic PNG for manual checks and the README example.
///
/// Usage: `dart run tool/make_cover.dart <output> [width] [height] [--jpeg]`
void main(List<String> arguments) {
  final positional = arguments.where((a) => !a.startsWith('--')).toList();
  final output = positional.isNotEmpty ? positional[0] : 'build/sample-cover.png';
  final width = positional.length > 1 ? int.parse(positional[1]) : 900;
  final height = positional.length > 2 ? int.parse(positional[2]) : 900;
  final jpeg = arguments.contains('--jpeg');

  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(24, 30, 46));

  final accent = img.ColorRgb8(0, 113, 227);
  final warm = img.ColorRgb8(236, 196, 122);
  img.fillRect(
    image,
    x1: (width * 0.12).round(),
    y1: (height * 0.14).round(),
    x2: (width * 0.88).round(),
    y2: (height * 0.86).round(),
    color: img.ColorRgb8(38, 46, 66),
  );
  img.drawCircle(
    image,
    x: (width * 0.38).round(),
    y: (height * 0.34).round(),
    radius: (width * 0.11).round(),
    color: warm,
  );
  img.fillRect(
    image,
    x1: (width * 0.22).round(),
    y1: (height * 0.48).round(),
    x2: (width * 0.78).round(),
    y2: (height * 0.68).round(),
    color: accent,
  );
  img.drawString(
    image,
    'LAIN COVER',
    font: img.arial24,
    x: (width * 0.3).round(),
    y: (height * 0.74).round(),
    color: img.ColorRgb8(245, 245, 247),
  );

  final file = File(output);
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(
    jpeg ? img.encodeJpg(image, quality: 90) : img.encodePng(image),
    flush: true,
  );
  stdout.writeln('${file.path} (${width}x$height, ${file.lengthSync()} bytes)');
}
