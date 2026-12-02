import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/data/services/comfyui_gallery_folders.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';

void main() {
  test(
    'persistent gallery index reuses unchanged images and drops removed images',
    () async {
      final directory = await Directory.systemTemp.createTemp('comfyui-index-');
      addTearDown(() => directory.delete(recursive: true));
      final folder = await Directory('${directory.path}/photos').create();
      final store = ComfyUIWorkbenchStore(Directory('${directory.path}/app'));
      final original = File('${folder.path}/original.png');
      final removed = File('${folder.path}/removed.png');
      await original.writeAsBytes(
        image.encodePng(image.Image(width: 96, height: 64)),
      );
      await removed.writeAsBytes(
        image.encodePng(image.Image(width: 64, height: 64)),
      );
      final first = await scanComfyUIGalleryFolders([folder.path], {});
      expect(first.images, hasLength(2));
      await store.saveGalleryFolderIndex(first.images);

      final reopened = await ComfyUIWorkbenchStore(
        store.directory,
      ).loadGalleryFolderIndex();
      expect(reopened, hasLength(2));
      expect(
        reopened.values
            .firstWhere(
              (item) => item.record.outputPath!.endsWith('original.png'),
            )
            .file
            .resolution,
        (width: 96, height: 64),
      );
      var decoded = 0;
      final checked = await scanComfyUIGalleryFolders(
        [folder.path],
        reopened,
        onBatch: (images) => decoded += images.length,
      );
      expect(checked.images, hasLength(2));
      expect(decoded, 0);

      await removed.delete();
      await original.writeAsBytes(
        image.encodePng(image.Image(width: 70, height: 50)),
      );
      await original.setLastModified(
        DateTime.now().add(const Duration(seconds: 2)),
      );
      final updated = await scanComfyUIGalleryFolders([
        folder.path,
      ], checked.images);
      expect(updated.images, hasLength(1));
      expect(updated.images.values.single.file.resolution, (
        width: 70,
        height: 50,
      ));
    },
  );
}
