import 'dart:typed_data';

import 'package:flutter/services.dart';

const _channel = MethodChannel('com.mxm.fleet/driver_photo');

Future<Uint8List?> pickPhotoBytes() => _channel.invokeMethod<Uint8List>('pick');
