import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

enum ComfyUIObfuscationMode { auto, deobfuscate, obfuscate }

enum ComfyUIObfuscationAction { deobfuscated, obfuscated }

class ComfyUIObfuscatedImage {
  const ComfyUIObfuscatedImage({
    required this.pngBytes,
    required this.action,
    required this.width,
    required this.height,
  });

  final Uint8List pngBytes;
  final ComfyUIObfuscationAction action;
  final int width;
  final int height;
}

/// Processes [inputBytes] locally in a background isolate using the Gilbert 2D
/// space-filling curve pixel permutation compatible with 小番茄图片混淆.
Future<ComfyUIObfuscatedImage> processComfyUIObfuscatedImage(
  Uint8List inputBytes, {
  ComfyUIObfuscationMode mode = ComfyUIObfuscationMode.auto,
}) {
  final transferable = TransferableTypedData.fromList([inputBytes]);
  return Isolate.run(() {
    final raw = transferable.materialize().asUint8List();
    final decoded = img.decodeImage(raw);
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
      throw const FormatException('Unable to decode image');
    }
    final normalized = img.bakeOrientation(decoded);
    final width = normalized.width;
    final height = normalized.height;
    final rgba = _extractRgbaBytes(normalized);
    final result = processComfyUIObfuscatedRgba(
      rgba,
      width: width,
      height: height,
      mode: mode,
    );
    final outImage = img.Image.fromBytes(
      width: width,
      height: height,
      bytes: result.rgba.buffer,
      numChannels: 4,
      order: img.ChannelOrder.rgba,
    );
    return ComfyUIObfuscatedImage(
      pngBytes: Uint8List.fromList(img.encodePng(outImage)),
      action: result.action,
      width: width,
      height: height,
    );
  });
}

Uint8List _extractRgbaBytes(img.Image source) {
  final width = source.width;
  final height = source.height;
  final bytes = Uint8List(width * height * 4);
  var out = 0;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final p = source.getPixel(x, y);
      bytes[out++] = p.r.toInt();
      bytes[out++] = p.g.toInt();
      bytes[out++] = p.b.toInt();
      bytes[out++] = p.a.toInt();
    }
  }
  return bytes;
}

/// Pure RGBA-buffer permutation entry point (exposed for fast unit testing).
({Uint8List rgba, ComfyUIObfuscationAction action}) processComfyUIObfuscatedRgba(
  Uint8List sourceRgba, {
  required int width,
  required int height,
  ComfyUIObfuscationMode mode = ComfyUIObfuscationMode.auto,
}) {
  final total = width * height;
  if (total <= 1 || sourceRgba.length < total * 4) {
    return (
      rgba: Uint8List.fromList(sourceRgba),
      action: mode == ComfyUIObfuscationMode.obfuscate
          ? ComfyUIObfuscationAction.obfuscated
          : ComfyUIObfuscationAction.deobfuscated,
    );
  }
  final curve = gilbert2dIndices(width, height);
  final offset = _goldenRatioOffset(total);

  if (mode == ComfyUIObfuscationMode.obfuscate) {
    return (
      rgba: _permute(sourceRgba, curve, offset, obfuscate: true),
      action: ComfyUIObfuscationAction.obfuscated,
    );
  }

  final deobfuscated = _permute(sourceRgba, curve, offset, obfuscate: false);
  if (mode == ComfyUIObfuscationMode.deobfuscate) {
    return (
      rgba: deobfuscated,
      action: ComfyUIObfuscationAction.deobfuscated,
    );
  }

  // Auto mode compares local pixel-gradient smoothness between the original and
  // one Gilbert2d deobfuscation pass: scrambled noise has dramatically higher
  // neighbor contrast than the restored natural/anime image.
  final rawSmoothness = _neighborContrast(sourceRgba, width, height);
  final deobfSmoothness = _neighborContrast(deobfuscated, width, height);
  if (deobfSmoothness < rawSmoothness * 0.85) {
    return (
      rgba: deobfuscated,
      action: ComfyUIObfuscationAction.deobfuscated,
    );
  }
  return (
    rgba: _permute(sourceRgba, curve, offset, obfuscate: true),
    action: ComfyUIObfuscationAction.obfuscated,
  );
}

int _goldenRatioOffset(int total) => ((math.sqrt(5) - 1) / 2 * total).round();

Uint8List _permute(
  Uint8List sourceRgba,
  Int32List curve,
  int offset, {
  required bool obfuscate,
}) {
  final total = curve.length;
  final out = Uint8List(total * 4);
  for (var i = 0; i < total; i++) {
    final j = (i + offset) % total;
    final srcIdx = (obfuscate ? curve[i] : curve[j]) * 4;
    final dstIdx = (obfuscate ? curve[j] : curve[i]) * 4;
    out[dstIdx] = sourceRgba[srcIdx];
    out[dstIdx + 1] = sourceRgba[srcIdx + 1];
    out[dstIdx + 2] = sourceRgba[srcIdx + 2];
    out[dstIdx + 3] = sourceRgba[srcIdx + 3];
  }
  return out;
}

double _neighborContrast(Uint8List rgba, int width, int height) {
  if (width < 2 || height < 2) return 0;
  final stepX = math.max(1, width ~/ 64);
  final stepY = math.max(1, height ~/ 64);
  var sum = 0;
  var samples = 0;
  for (var y = 0; y < height - 1; y += stepY) {
    final rowOffset = y * width;
    for (var x = 0; x < width - 1; x += stepX) {
      final p = (rowOffset + x) * 4;
      final right = p + 4;
      final down = p + width * 4;
      sum +=
          (rgba[p] - rgba[right]).abs() +
          (rgba[p + 1] - rgba[right + 1]).abs() +
          (rgba[p + 2] - rgba[right + 2]).abs() +
          (rgba[p] - rgba[down]).abs() +
          (rgba[p + 1] - rgba[down + 1]).abs() +
          (rgba[p + 2] - rgba[down + 2]).abs();
      samples += 2;
    }
  }
  return samples == 0 ? 0 : sum / samples;
}

/// Computes linear pixel indices (`y * width + x`) along the Gilbert 2D curve.
Int32List gilbert2dIndices(int width, int height) {
  final indices = Int32List(width * height);
  var cursor = 0;

  void generate(int x, int y, int ax, int ay, int bx, int by) {
    final w = (ax + ay).abs();
    final h = (bx + by).abs();
    final dax = ax.sign;
    final day = ay.sign;
    final dbx = bx.sign;
    final dby = by.sign;

    if (h == 1) {
      var cx = x;
      var cy = y;
      for (var i = 0; i < w; i++) {
        indices[cursor++] = cy * width + cx;
        cx += dax;
        cy += day;
      }
      return;
    }
    if (w == 1) {
      var cx = x;
      var cy = y;
      for (var i = 0; i < h; i++) {
        indices[cursor++] = cy * width + cx;
        cx += dbx;
        cy += dby;
      }
      return;
    }

    // Arithmetic shift matches JS Math.floor(v / 2) for negative vectors.
    var ax2 = ax >> 1;
    var ay2 = ay >> 1;
    var bx2 = bx >> 1;
    var by2 = by >> 1;

    final w2 = (ax2 + ay2).abs();
    final h2 = (bx2 + by2).abs();

    if (2 * w > 3 * h) {
      if (w2.isOdd && w > 2) {
        ax2 += dax;
        ay2 += day;
      }
      generate(x, y, ax2, ay2, bx, by);
      generate(x + ax2, y + ay2, ax - ax2, ay - ay2, bx, by);
    } else {
      if (h2.isOdd && h > 2) {
        bx2 += dbx;
        by2 += dby;
      }
      generate(x, y, bx2, by2, ax2, ay2);
      generate(x + bx2, y + by2, ax, ay, bx - bx2, by - by2);
      generate(
        x + (ax - dax) + (bx2 - dbx),
        y + (ay - day) + (by2 - dby),
        -bx2,
        -by2,
        -(ax - ax2),
        -(ay - ay2),
      );
    }
  }

  if (width >= height) {
    generate(0, 0, width, 0, 0, height);
  } else {
    generate(0, 0, 0, height, width, 0);
  }
  return indices;
}
