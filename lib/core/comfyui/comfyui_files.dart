import 'dart:io';

import 'package:uuid/uuid.dart';

Future<void> writeComfyUIFile(File destination, List<int> bytes) async {
  await destination.parent.create(recursive: true);
  final temp = File('${destination.path}.${const Uuid().v4()}.tmp');
  try {
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(destination.path);
  } finally {
    if (await temp.exists()) await temp.delete();
  }
}
