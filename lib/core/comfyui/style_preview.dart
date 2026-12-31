import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Build a fresh RGB raster so source EXIF, prompt chunks, and profiles
/// cannot travel to the vision client.
Future<String?> stylePreview(Uint8List bytes) => Isolate.run(() {
  try {
    final decoded = img.decodeImage(bytes, frame: 0);
    if (decoded == null) return null;
    final small = decoded.width <= 640 && decoded.height <= 640
        ? decoded
        : img.copyResize(
            decoded,
            width: decoded.width >= decoded.height ? 640 : null,
            height: decoded.height > decoded.width ? 640 : null,
            interpolation: img.Interpolation.average,
          );
    final rgb = img.Image.fromBytes(
      width: small.width,
      height: small.height,
      bytes: small.getBytes(order: img.ChannelOrder.rgb).buffer,
      order: img.ChannelOrder.rgb,
    );
    return base64Encode(img.encodeJpg(rgb, quality: 86));
  } catch (_) {
    return null;
  }
});
