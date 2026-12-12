import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:fleetwise_mobile/services/photo_picker.dart';

void main() {
  test('encodes a resized profile image within the API storage limit', () {
    final source = img.Image(width: 1200, height: 900);
    final encoded = encodeProfilePhoto(
      Uint8List.fromList(img.encodePng(source)),
      maxDimension: 720,
    );

    expect(encoded, startsWith('data:image/jpeg;base64,'));
    expect(encoded.length, lessThanOrEqualTo(680000));
    final decoded = img.decodeImage(base64Decode(encoded.split(',').last));
    expect(decoded, isNotNull);
    expect(decoded!.width, lessThanOrEqualTo(720));
    expect(decoded.height, lessThanOrEqualTo(720));
  });
}
