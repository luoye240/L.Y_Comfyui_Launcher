import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/data/services/comfyui_workflow_file.dart';
import 'package:nai_launcher/data/services/metadata/unified_metadata_parser.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('workflow-files-'));
  tearDown(() async => root.delete(recursive: true));

  const editor = '{"nodes":[{"id":1}],"links":[],"version":0.4}';
  const prompt = '{"7":{"class_type":"PreviewImage","inputs":{}}}';

  Future<List<String>> read(String name, List<int> bytes) async {
    final file = await File(p.join(root.path, name)).writeAsBytes(bytes);
    final sources = await readComfyUIWorkflowSources(file.path);
    return sources.map(utf8.decode).toList();
  }

  test('JSON is kept verbatim', () async {
    expect(await read('fixture.JSON', utf8.encode('$editor\n')), ['$editor\n']);
  });

  test(
    'PNG editor details take precedence over the executable prompt',
    () async {
      final png = image.encodePng(image.Image(width: 2, height: 2));
      final embedded = UnifiedMetadataParser.embedPngTextFields(png, {
        'prompt': prompt,
        'workflow': editor,
        'other': 'ignored',
      });
      expect(await read('workflow.png', embedded), [editor, prompt]);
      final promptOnly = UnifiedMetadataParser.embedPngTextFields(png, {
        'prompt': prompt,
      });
      expect(await read('prompt.png', promptOnly), [prompt]);
      await expectLater(
        read('ordinary.png', png),
        throwsA(ComfyUIWorkflowFileIssue.noWorkflow),
      );
    },
  );

  test('WebP and JPEG use the ComfyUI EXIF prefixes', () async {
    final pixels = image.Image(width: 2, height: 2);
    pixels.exif.imageIfd
      ..make = 'workflow:$editor'
      ..model = 'prompt:$prompt';
    expect(await read('workflow.jpeg', image.encodeJpg(pixels)), [
      editor,
      prompt,
    ]);

    final tiff = image.OutputBuffer();
    pixels.exif.write(tiff);
    final exif = [...ascii.encode('Exif\u0000\u0000'), ...tiff.getBytes()];
    final simpleWebp = base64Decode(
      'UklGRh4AAABXRUJQVlA4TBEAAAAvAUAAAAdQ0IpUq/+BiOh/AAA=',
    );
    Uint8List little32(int number) =>
        (ByteData(4)..setUint32(0, number, Endian.little)).buffer.asUint8List();
    final body = [
      ...simpleWebp.sublist(8),
      ...ascii.encode('EXIF'),
      ...little32(exif.length),
      ...exif,
      if (exif.length.isOdd) 0,
    ];
    final webp = [...ascii.encode('RIFF'), ...little32(body.length), ...body];
    expect(await read('workflow.webp', webp), [editor, prompt]);
  });
}
