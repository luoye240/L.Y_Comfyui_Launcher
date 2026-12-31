// Standalone integration fixture. No Flutter engine, file store or ComfyUI.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:nai_launcher/core/comfyui/workbench_control.dart';

Future<void> main() async {
  var starts = 0;
  var cancelled = 0;
  final audit = <List<String>>[];
  final server = WorkbenchControl(
    port: 0,
    permissions: {
      'workflows',
      if (Platform.environment['TEST_DSH_SCOPE'] != '1') 'generate',
      if (Platform.environment['TEST_DSH_SCOPE'] == '1') 'models',
      if (Platform.environment['TEST_LORAS'] == '1') 'loras',
      if (Platform.environment['TEST_STYLE'] == '1') 'style',
    },
    onActivity: (client, action, outcome) =>
        audit.add([client, action, outcome]),
    budget: 3,
    digest: Platform.environment['TEST_DIGEST']!,
    query: (action, args) async => {
      'action': action,
      'args': args,
      'starts': starts,
      'audit': audit,
    },
    prepare: (args) {
      requireControl(
        (args['loras'] as List?)?.isNotEmpty != true ||
            Platform.environment['TEST_LORAS'] == '1',
        'permission_denied',
      );
      if (args['prompt'] == 'blocked embedded LoRA') {
        throw const ControlError(
          'embedded_lora_not_authorized',
          node: '943',
          index: 0,
        );
      }
      if (args['prompt'] == 'invalid') {
        throw const ControlError('invalid_prompt');
      }
      return (
        settings: {'seed': args['seed'], 'loras': args['loras']},
        start: () {
          starts++;
          final done = Completer<int?>();
          if (args['prompt'] != 'hold') done.complete(50);
          return (
            done: done.future,
            preview: () => 'Zml4dHVyZQ==',
            cancel: () {
              cancelled++;
              done.complete(null);
            },
          );
        },
      );
    },
  );
  stdout.writeln(await server.listen());
  if (Platform.environment['TEST_DSH_SCOPE'] == '1') {
    await for (final line
        in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
      if (line == 'stop') break;
      if (line != 'revoke-models' && line != 'grant-models') {
        throw StateError('Unknown fixture command');
      }
      server.updateScope(
        permissions: {'workflows', if (line == 'grant-models') 'models'},
        denied: const {},
        budget: 3,
      );
      stdout.writeln(server.scopeRevision);
    }
  } else {
    await stdin.transform(utf8.decoder).first;
  }
  await server.close(cancelJobs: true);
  try {
    await server.execute('status', {});
    throw StateError('Control still active');
  } on ControlError catch (e) {
    stdout.writeln(jsonEncode({'cancelled': cancelled, 'error': e.code}));
  }
}
