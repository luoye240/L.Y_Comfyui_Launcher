import 'dart:async';
import 'dart:typed_data';

import 'package:super_clipboard/super_clipboard.dart';

class Pasteboard {
  static Future<void> writeImage(Uint8List? bytes) async {
    if (bytes == null || bytes.isEmpty) return;
    final clipboard = SystemClipboard.instance;
    if (clipboard == null) return;
    final item = DataWriterItem()..add(Formats.png(bytes));
    await clipboard.write([item]);
  }

  static Future<Uint8List?> get image async {
    final clipboard = SystemClipboard.instance;
    if (clipboard == null) return null;
    final reader = await clipboard.read();
    for (final format in [Formats.png, Formats.jpeg, Formats.webp]) {
      if (reader.canProvide(format)) {
        final c = Completer<Uint8List?>();
        reader.getFile(
          format,
          (file) async {
            final bytes = await file.readAll();
            if (!c.isCompleted) c.complete(bytes);
          },
          onError: (_) {
            if (!c.isCompleted) c.complete(null);
          },
        );
        final res = await c.future;
        if (res != null && res.isNotEmpty) return res;
      }
    }
    return null;
  }

  static Future<List<String>> files() async {
    final clipboard = SystemClipboard.instance;
    if (clipboard == null) return const [];
    final reader = await clipboard.read();
    final out = <String>[];
    for (final item in reader.items) {
      if (item.canProvide(Formats.fileUri)) {
        final c = Completer<void>();
        item.getValue(
          Formats.fileUri,
          (uri) {
            if (uri != null) {
              try {
                out.add(uri.toFilePath());
              } catch (_) {}
            }
            if (!c.isCompleted) c.complete();
          },
          onError: (_) {
            if (!c.isCompleted) c.complete();
          },
        );
        await c.future;
      }
    }
    return out;
  }
}
