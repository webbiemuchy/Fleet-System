import 'dart:async';
import 'dart:html' as html;
import 'dart:typed_data';

Future<Uint8List?> pickPhotoBytes() async {
  final input = html.FileUploadInputElement()..accept = 'image/*';
  input.click();
  await input.onChange.first.timeout(const Duration(minutes: 2));
  final files = input.files;
  final file = files == null || files.isEmpty ? null : files.first;
  if (file == null) return null;
  final reader = html.FileReader()..readAsArrayBuffer(file);
  await reader.onLoad.first.timeout(const Duration(minutes: 2));
  final result = reader.result;
  return result is ByteBuffer ? result.asUint8List() : null;
}
