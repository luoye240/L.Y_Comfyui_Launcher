import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/core/comfyui/workbench_control.dart';

void main() {
  test(
    'approval scope changed during local preflight does not reserve budget or start',
    () async {
      var starts = 0;
      final check = Completer<ControlPlan>();
      final server = WorkbenchControl(
        digest: '1' * 64,
        budget: 2,
        permissions: {'generate'},
        query: (_, _) async => {},
        prepare: (_) => check.future,
      );
      addTearDown(server.close);
      final first = server.execute('generate', {
        'request_id': 'preflight-first',
      });
      final guard = expectLater(
        first,
        throwsA(
          isA<ControlError>().having((e) => e.code, 'code', 'scope_changed'),
        ),
      );
      await expectLater(
        server.execute('generate', {'request_id': 'preflight-duplicate'}),
        throwsA(
          isA<ControlError>().having(
            (e) => e.code,
            'code',
            'generation_preparing',
          ),
        ),
      );
      server.updateScope(
        permissions: {},
        denied: {'flow:approved@1:generate'},
        budget: 2,
      );
      check.complete((
        settings: {'workflow': 'approved@1', 'loras': []},
        start: () {
          starts++;
          return (
            done: Future<int?>.value(20),
            cancel: () {},
            preview: () => null,
          );
        },
      ));
      await guard;
      expect(starts, 0);
      expect(server.remaining, 2);
    },
  );
}
