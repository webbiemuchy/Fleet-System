import 'package:flutter/services.dart';

const _channel = MethodChannel('com.mxm.fleet/driver_photo');

Future<void> exportCsv(String filename, String contents) =>
    _channel.invokeMethod<void>('shareCsv', {
      'filename': filename,
      'contents': contents,
    });
