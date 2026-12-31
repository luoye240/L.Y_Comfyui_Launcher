import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:nai_launcher/core/comfyui/style_preview.dart';
import 'package:nai_launcher/core/comfyui/workbench_control.dart';

void check(bool value, String note) {
  if (!value) throw StateError(note);
  print('PASS $note');
}

Future<void> main() async {
  final src = img.Image(width: 800, height: 400)
    ..textData = {'prompt': 'secret-marker'};
  final jpeg = base64Decode((await stylePreview(img.encodePng(src)))!);
  final raster = img.decodeJpg(jpeg)!;
  check(raster.width == 640 && raster.height == 320, 'bounded RGB preview');
  check(
    !latin1.decode(jpeg).contains('secret-marker'),
    'no embedded source prompt',
  );
  check(await stylePreview(Uint8List(4)) == null, 'invalid bytes fail closed');
  for (final limit in [2, 5]) {
    final server = WorkbenchControl(
      digest: 'a' * 64,
      budget: limit,
      permissions: {'generate', 'style'},
      query: (_, _) async => {},
      prepare: (args) => (
        settings: args,
        start: () => (
          done: Future<int?>.value(1),
          cancel: () {},
          preview: () => base64Encode(jpeg),
        ),
      ),
    );
    await server.execute('style_start', {
      'goal': 'mock',
      'limit': limit,
      'seed': 42,
    });
    server.pauseStyle(true);
    try {
      await server.execute('style_resume', {});
      throw StateError('bypass');
    } on ControlError catch (e) {
      check(e.code == 'desktop_paused', 'desktop pause protected');
    }
    server.pauseStyle(false);
    for (var i = 0; i < (limit == 2 ? 2 : 4); i++) {
      final row = await server.execute('style_step', {
        'prompt': 'test',
        'request_id': 'candidate$i',
      });
      await Future<void>.delayed(Duration.zero);
      await server.execute('style_preview', {'job': row['job']});
      await server.execute('style_review', {
        'job': row['job'],
        'score': 70 - i,
        'note': 'test',
      });
    }
    check(
      server.styleStatus['state'] == (limit == 2 ? 'limit' : 'plateau'),
      'stop condition $limit',
    );
    check(
      server.styleStatus['best'] == server.styleStatus['rounds'][0]['job'],
      'preserve strongest',
    );
    await server.close();
  }
}
