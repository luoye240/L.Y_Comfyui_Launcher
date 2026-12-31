import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate' show TransferableTypedData;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as image;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../utils/isolate_pool.dart';

({int width, int height}) _fitThumbDimensions(
  int sourceWidth,
  int sourceHeight,
  int maxDimension,
) {
  if (sourceWidth <= 0 || sourceHeight <= 0) {
    return (width: maxDimension, height: maxDimension);
  }
  final largest = math.max(sourceWidth, sourceHeight);
  if (largest <= maxDimension) {
    return (width: sourceWidth, height: sourceHeight);
  }
  if (sourceWidth >= sourceHeight) {
    final w = maxDimension;
    final h = math.max(1, (sourceHeight * maxDimension / sourceWidth).round());
    return (width: w, height: h);
  }
  final h = maxDimension;
  final w = math.max(1, (sourceWidth * maxDimension / sourceHeight).round());
  return (width: w, height: h);
}

Uint8List _encodeJpgFromRgba(
  ({TransferableTypedData pixels, int width, int height, int quality}) req,
) {
  final bytes = req.pixels.materialize().asUint8List();
  final img = image.Image.fromBytes(
    width: req.width,
    height: req.height,
    bytes: bytes.buffer,
    bytesOffset: bytes.offsetInBytes,
    numChannels: 4,
    order: image.ChannelOrder.rgba,
  );
  return Uint8List.fromList(image.encodeJpg(img, quality: req.quality));
}

Uint8List? _encodeThumbFallback(
  ({String sourcePath, int maxDimension, int quality}) req,
) {
  try {
    final file = File(req.sourcePath);
    if (!file.existsSync()) return null;
    final decoded = image.decodeImage(file.readAsBytesSync());
    if (decoded == null) return null;
    final fitted = _fitThumbDimensions(
      decoded.width,
      decoded.height,
      req.maxDimension,
    );
    final resized = (decoded.width == fitted.width &&
            decoded.height == fitted.height)
        ? decoded
        : image.copyResize(
            decoded,
            width: fitted.width,
            height: fitted.height,
            interpolation: image.Interpolation.linear,
          );
    return Uint8List.fromList(image.encodeJpg(resized, quality: req.quality));
  } catch (_) {
    return null;
  }
}

class _ThumbJob {
  _ThumbJob({
    required this.rawKey,
    required this.hashKey,
    required this.sourcePath,
    required this.targetPath,
    required this.maxDimension,
    required this.completer,
  });

  final String rawKey;
  final String hashKey;
  final String sourcePath;
  final String targetPath;
  final int maxDimension;
  final Completer<String?> completer;
  final List<bool Function()> activeChecks = [];

  bool get isAnyActive =>
      activeChecks.isEmpty || activeChecks.any((check) => check());
}

/// Non-blocking, native-decoded JPEG thumbnail cache for ComfyUI gallery tiles.
///
/// Mirrors the studio gallery pipeline:
/// - Never calls synchronous `existsSync()` or SHA-256 on the UI build path.
/// - Scans `thumb-cache` filenames once asynchronously on initialization.
/// - Decodes + downsamples large PNGs once via Flutter's native C++
///   `ui.ImageDescriptor` / `instantiateCodec`, then JPEG-encodes the tiny
///   RGBA buffer via [ComputeGate] and writes without `flush: true`.
/// - Supports LIFO cancellation checks so tiles scrolled past drop cleanly.
class ComfyUIGalleryThumbCache {
  ComfyUIGalleryThumbCache(
    this.directory, {
    this.maxConcurrent = 2,
    this.maxQueue = 48,
    this.enabled = true,
  });

  final Directory directory;
  final int maxConcurrent;
  final int maxQueue;
  final bool enabled;

  final Map<String, String> _memoryPaths = {};
  final Map<String, String> _hashKeys = {};
  final Set<String> _failed = {};
  final Map<String, _ThumbJob> _queuedMap = {};
  final Queue<_ThumbJob> _queue = Queue<_ThumbJob>();
  final Map<String, Future<String?>> _inFlight = {};
  Set<String>? _diskNames;
  Future<void>? _initFuture;
  int _activeWorkers = 0;
  bool _dirCreated = false;
  bool _disposed = false;

  static String rawKey(String sourcePath) => sourcePath.trim();

  String _hashKeyForRaw(String raw) => _hashKeys.putIfAbsent(
    raw,
    () => sha256.convert(utf8.encode(raw)).toString().substring(0, 24),
  );

  String _fileNameForHash(String hashKey) => '$hashKey.jpg';

  File thumbFile(String hashKey) =>
      File(p.join(directory.path, _fileNameForHash(hashKey)));

  /// O(1) synchronous memory lookup only — zero hashing and zero disk I/O.
  String? fastCachedPath(String sourcePath) {
    if (!enabled || _disposed || sourcePath.isEmpty) return null;
    return _memoryPaths[rawKey(sourcePath)];
  }

  /// Scans existing cached thumbnail filenames once asynchronously.
  Future<void> ensureInitialized() {
    if (!enabled || _disposed) return Future.value();
    if (_diskNames != null) return Future.value();
    return _initFuture ??= _scanDiskIndex();
  }

  Future<void> _scanDiskIndex() async {
    final names = <String>{};
    try {
      if (await directory.exists()) {
        _dirCreated = true;
        await for (final entity in directory.list(followLinks: false)) {
          if (_disposed) return;
          if (entity is File) {
            names.add(p.basename(entity.path));
          }
        }
      }
    } on FileSystemException {
      // Directory unreadable or missing; proceed with empty index.
    }
    _diskNames = names;
  }

  /// Resolves an existing thumbnail from memory/disk index or generates one
  /// asynchronously. Returns `null` if cancelled, failed, or missing.
  Future<String?> resolve(
    String sourcePath, {
    int maxDimension = 360,
    bool Function()? isStillActive,
  }) async {
    if (!enabled || _disposed || sourcePath.isEmpty) return null;
    final raw = rawKey(sourcePath);
    if (_memoryPaths[raw] case final hit?) return hit;
    if (_failed.contains(raw)) return null;

    await ensureInitialized();
    if (_disposed) return null;
    if (isStillActive != null && !isStillActive()) return null;

    if (_memoryPaths[raw] case final hit?) return hit;
    final hashKey = _hashKeyForRaw(raw);
    final fileName = _fileNameForHash(hashKey);
    final file = thumbFile(hashKey);
    if (_diskNames?.contains(fileName) ?? false) {
      _memoryPaths[raw] = file.path;
      return file.path;
    }

    if (_inFlight[raw] case final existingFuture?) {
      return existingFuture;
    }

    if (_queuedMap[raw] case final queuedJob?) {
      if (isStillActive != null) {
        queuedJob.activeChecks.add(isStillActive);
      }
      return queuedJob.completer.future;
    }

    while (_queue.length >= maxQueue) {
      final dropped = _queue.removeFirst();
      _queuedMap.remove(dropped.rawKey);
      if (!dropped.completer.isCompleted) {
        dropped.completer.complete(null);
      }
    }

    final completer = Completer<String?>();
    final job = _ThumbJob(
      rawKey: raw,
      hashKey: hashKey,
      sourcePath: sourcePath,
      targetPath: file.path,
      maxDimension: maxDimension,
      completer: completer,
    );
    if (isStillActive != null) {
      job.activeChecks.add(isStillActive);
    }
    _queuedMap[raw] = job;
    _queue.addLast(job);
    _pump();
    return completer.future;
  }

  void _pump() {
    while (!_disposed &&
        _activeWorkers < maxConcurrent &&
        _queue.isNotEmpty) {
      final job = _queue.removeLast(); // Most-recent visible request first.
      _queuedMap.remove(job.rawKey);
      if (!job.isAnyActive) {
        if (!job.completer.isCompleted) job.completer.complete(null);
        continue;
      }
      _activeWorkers++;
      final future = _runJob(job);
      _inFlight[job.rawKey] = future;
    }
  }

  Future<String?> _runJob(_ThumbJob job) async {
    try {
      if (!job.isAnyActive || _disposed) {
        if (!job.completer.isCompleted) job.completer.complete(null);
        return null;
      }
      if (!_dirCreated) {
        await directory.create(recursive: true);
        _dirCreated = true;
      }
      final bytes = await _renderThumbnailBytes(job.sourcePath, job.maxDimension);
      if (_disposed) {
        if (!job.completer.isCompleted) job.completer.complete(null);
        return null;
      }
      if (bytes == null || bytes.isEmpty) {
        _failed.add(job.rawKey);
        if (!job.completer.isCompleted) job.completer.complete(null);
        return null;
      }
      await _writeFileFast(File(job.targetPath), bytes);
      if (_disposed) {
        if (!job.completer.isCompleted) job.completer.complete(null);
        return null;
      }
      _diskNames?.add(_fileNameForHash(job.hashKey));
      _memoryPaths[job.rawKey] = job.targetPath;
      if (!job.completer.isCompleted) job.completer.complete(job.targetPath);
      return job.targetPath;
    } catch (_) {
      _failed.add(job.rawKey);
      if (!job.completer.isCompleted) job.completer.complete(null);
      return null;
    } finally {
      _inFlight.remove(job.rawKey);
      _activeWorkers--;
      if (!_disposed) _pump();
    }
  }

  Future<Uint8List?> _renderThumbnailBytes(
    String sourcePath,
    int maxDimension,
  ) async {
    final file = File(sourcePath);
    if (!await file.exists()) return null;
    final raw = await file.readAsBytes();
    if (_disposed) return null;

    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? decodedImage;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(raw);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final fitted = _fitThumbDimensions(
        descriptor.width,
        descriptor.height,
        maxDimension,
      );
      codec = await descriptor.instantiateCodec(
        targetWidth: fitted.width,
        targetHeight: fitted.height,
      );
      decodedImage = (await codec.getNextFrame()).image;
      final byteData = await decodedImage.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (byteData == null) return null;
      final rgba = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      return await ComputeGate().runCompute(
        _encodeJpgFromRgba,
        (
          pixels: TransferableTypedData.fromList([rgba]),
          width: decodedImage.width,
          height: decodedImage.height,
          quality: 82,
        ),
        debugLabel: 'comfyui_thumb_jpg',
      );
    } catch (_) {
      // Fallback for formats unsupported by ImageDescriptor or non-UI test VMs.
      return await ComputeGate().runCompute(
        _encodeThumbFallback,
        (sourcePath: sourcePath, maxDimension: maxDimension, quality: 82),
        debugLabel: 'comfyui_thumb_fallback',
      );
    } finally {
      decodedImage?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  Future<void> _writeFileFast(File destination, Uint8List bytes) async {
    final temp = File('${destination.path}.${const Uuid().v4()}.tmp');
    try {
      await temp.writeAsBytes(bytes, flush: false);
      await temp.rename(destination.path);
    } finally {
      if (await temp.exists()) {
        try {
          await temp.delete();
        } catch (_) {}
      }
    }
  }

  void dispose() {
    _disposed = true;
    while (_queue.isNotEmpty) {
      final job = _queue.removeFirst();
      if (!job.completer.isCompleted) job.completer.complete(null);
    }
    _queuedMap.clear();
  }
}
