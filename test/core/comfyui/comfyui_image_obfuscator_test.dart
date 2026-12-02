import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nai_launcher/core/comfyui/comfyui_image_obfuscator.dart';

Uint8List _gradientPng(int width, int height) {
  final image = img.Image(width: width, height: height, numChannels: 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      image.setPixelRgba(
        x,
        y,
        (x * 255 ~/ (width > 1 ? width - 1 : 1)),
        (y * 255 ~/ (height > 1 ? height - 1 : 1)),
        ((x + y) * 127 ~/ (width + height)),
        255,
      );
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  test('gilbert2dIndices covers every pixel once for even and odd sizes', () {
    for (final (w, h) in [(64, 64), (97, 53), (41, 89), (1, 17), (19, 1)]) {
      final curve = gilbert2dIndices(w, h);
      expect(curve.length, w * h);
      expect(curve.toSet().length, w * h);
    }
  });

  test('obfuscate and deobfuscate round-trip losslessly and auto-detect works', () async {
    for (final (w, h) in [(64, 64), (97, 53), (41, 89)]) {
      final originalPng = _gradientPng(w, h);
      final obf = await processComfyUIObfuscatedImage(
        originalPng,
        mode: ComfyUIObfuscationMode.auto,
      );
      expect(obf.action, ComfyUIObfuscationAction.obfuscated);
      expect((obf.width, obf.height), (w, h));
      expect(obf.pngBytes, isNot(equals(originalPng)));

      final restored = await processComfyUIObfuscatedImage(
        obf.pngBytes,
        mode: ComfyUIObfuscationMode.auto,
      );
      expect(restored.action, ComfyUIObfuscationAction.deobfuscated);

      final before = img.decodePng(originalPng)!;
      final after = img.decodePng(restored.pngBytes)!;
      expect((after.width, after.height), (w, h));
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final p1 = before.getPixel(x, y);
          final p2 = after.getPixel(x, y);
          expect(
            (p2.r.toInt(), p2.g.toInt(), p2.b.toInt(), p2.a.toInt()),
            (p1.r.toInt(), p1.g.toInt(), p1.b.toInt(), p1.a.toInt()),
          );
        }
      }
    }
  });
}
