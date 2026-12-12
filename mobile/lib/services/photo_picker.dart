import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'photo_picker_native.dart' if (dart.library.html) 'photo_picker_web.dart'
    as picker;

Future<Uint8List?> pickPhotoBytes() => picker.pickPhotoBytes();

String encodeProfilePhoto(Uint8List bytes, {required int maxDimension}) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('Unsupported image');

  for (var edge = maxDimension; edge >= 128; edge = (edge * 0.75).round()) {
    final resized = decoded.width > edge || decoded.height > edge
        ? img.copyResize(
            decoded,
            width: decoded.width >= decoded.height ? edge : null,
            height: decoded.height > decoded.width ? edge : null,
          )
        : decoded;
    for (final quality in [78, 64, 50, 38]) {
      final encoded = img.encodeJpg(resized, quality: quality);
      final data = 'data:image/jpeg;base64,${base64Encode(encoded)}';
      if (data.length <= 680000) return data;
    }
  }
  throw const FormatException(
      'Image is too large to save. Choose a smaller image.');
}
