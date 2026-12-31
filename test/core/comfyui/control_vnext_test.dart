import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/core/comfyui/comfyui_text_to_image.dart';
import 'package:nai_launcher/core/comfyui/comfyui_workflow_loras.dart';
import 'package:nai_launcher/core/comfyui/control_workflows.dart';
import 'package:nai_launcher/core/comfyui/workbench_control.dart';
import 'package:nai_launcher/core/comfyui/workflow_template.dart';

WorkflowTemplate dual() {
  final original = ComfyUITextToImage.template;
  final graph =
      jsonDecode(jsonEncode(original.workflowJson)) as Map<String, dynamic>;
  final Map<String, Object?> defaults = {
    'checkpoint': 'model.safetensors',
    'positive': 'literal',
    'negative': '',
    'width': 832,
    'height': 1920,
    'steps': 18,
    'cfg': 3.0,
    'sampler': 'euler',
    'scheduler': 'simple',
    'seed': 111,
  };
  final manifest =
      jsonDecode(jsonEncode(original.toManifestJson())) as Map<String, dynamic>;
  manifest['id'] = 'stage8-fixture';
  for (final slot in (manifest['slots'] as List).where(
    (x) => x['direction'] == 'parameter',
  )) {
    if (slot['id'] == 'seed') {
      slot['node_id'] = '982';
      slot['field'] = 'seed';
    } else {
      graph[slot['node_id']]['inputs'][slot['field']] = defaults[slot['id']];
    }
  }
  graph['982'] = {
    'class_type': 'SeedNode',
    'inputs': {'seed': 111},
  };
  graph['5']['class_type'] = 'KSamplerAdvanced';
  graph['5']['inputs'].addAll({
    'start_at_step': 0,
    'end_at_step': 15,
    'noise_seed': ['982', 0],
  });
  graph['858'] = jsonDecode(jsonEncode(graph['5']));
  graph['858']['inputs'].addAll({
    'latent_image': ['5', 0],
    'steps': 25,
    'start_at_step': 6,
    'end_at_step': 25,
  });
  graph['6']['inputs']['samples'] = ['858', 0];
  return WorkflowTemplate.fromJson(manifest, graph);
}

void main() {
  test(
    'desktop grant keeps custom nodes and linked seeds without editing the source',
    () {
      final t = dual();
      t.workflowJson['982']['class_type'] = 'Seed (rgthree)';
      t.workflowJson['858']['inputs']['end_at_step'] = 90;
      final before = controlWorkflowDigest(t);
      expect(controlUnsupportedReason(t), 'unsupported_node_type');
      final plan = controlExecutableTemplate(t, desktop: true);
      expect(controlSamplerFields(plan)['858'], contains('steps'));
      expect(controlSamplerFields(plan)['858'], isNot(contains('seed')));
      validateControlWindows(plan, plan.workflowJson);
      expect(controlWorkflowDigest(t), before);
      expect(controlUnsupportedReason(t), 'unsupported_node_type');
      final height = WorkflowSlot.fromJson({
        ...t.parameterSlots.firstWhere((s) => s.id == 'height').toJson(),
        'field': 'resolution_json',
        'json_member': 'height',
        'step': 1,
      });
      expect(ComfyUITextToImage.validDimension(1080, height), isTrue);
      expect(ComfyUITextToImage.validDimension(1081, height), isFalse);
    },
  );
  test('directory capacity and literal sampler field restriction', () {
    final t = dual();
    expect(controlUnsupportedReason(t), isNull);
    expect(controlFixedSeed(t), isTrue);
    expect(
      controlSamplerFields(t)['858'],
      containsAll(['steps', 'cfg', 'start_at_step', 'end_at_step']),
    );
    expect(
      controlSamplerFields(ComfyUITextToImage.template)['5'],
      containsAll(['steps', 'cfg', 'sampler', 'scheduler']),
    );
    expect(controlSamplerFields(t)['858'], isNot(contains('noise_seed')));
    t.workflowJson['982']['class_type'] = 'LoadImageFromURL';
    expect(controlUnsupportedReason(t), 'unsupported_node_type');
    expect(controlFixedSeed(t), isFalse);
  });
  test(
    'two sampler overrides leave graph links, text and shared seed intact',
    () {
      final t = dual(), before = jsonEncode(dual().workflowJson);
      final values = controlOverrides(
        t,
        {
          '5': {'steps': 8, 'cfg': 1, 'end_at_step': 8},
          '858': {'steps': 12, 'cfg': 1, 'end_at_step': 12},
        },
        {},
        allowed: (_, _) => true,
        samplers: ['euler'],
        schedulers: ['simple'],
      );
      final graph = ComfyUITextToImage.build(
        ComfyUITextToImageParameters(
          importedWorkflow: t,
          positive: 'literal',
          negative: '',
          checkpoint: 'model.safetensors',
          seed: 123,
          width: 832,
          height: 1920,
          steps: 8,
          cfg: 1,
          sampler: 'euler',
          scheduler: 'simple',
          samplerOverrides: values,
        ),
      );
      validateControlWindows(t, graph);
      expect(graph['5']['inputs']['steps'], 8);
      expect(graph['858']['inputs']['steps'], 12);
      expect(graph['858']['inputs']['cfg'], 1);
      expect(graph['858']['inputs']['latent_image'], ['5', 0]);
      expect(graph['858']['inputs']['noise_seed'], ['982', 0]);
      expect(graph['5']['inputs']['noise_seed'], ['982', 0]);
      expect(graph['982']['inputs']['seed'], 123);
      expect(graph['2']['inputs']['text'], 'literal');
      expect(jsonEncode(t.workflowJson), before);
      graph['5']['inputs']['end_at_step'] = 15;
      expect(
        () => validateControlWindows(t, graph),
        throwsA(isA<ControlError>()),
      );
    },
  );
  test(
    'arbitrary nodes, seed, limits, conflicts and ungranted fields fail closed',
    () {
      final t = dual();
      for (final pair in [
        (
          {
            '982': {'seed': 10},
          },
          <String, dynamic>{},
        ),
        (
          {
            '858': {'noise_seed': 1},
          },
          <String, dynamic>{},
        ),
        (
          {
            '858': {'cfg': 31},
          },
          <String, dynamic>{},
        ),
        (
          {
            '858': {'steps': 12.5},
          },
          <String, dynamic>{},
        ),
        (
          {
            '5': {'steps': 8},
          },
          {'steps': 20},
        ),
        (
          {
            '858': {'scheduler': 'simple'},
          },
          <String, dynamic>{},
        ),
      ]) {
        expect(
          () => controlOverrides(
            t,
            pair.$1,
            pair.$2,
            allowed: (_, f) => f != 'scheduler',
            samplers: [],
            schedulers: ['simple'],
          ),
          throwsA(isA<ControlError>()),
        );
      }
    },
  );
  test(
    'revocation updates scope immediately, aborts in-flight reads, never refunds submitted jobs',
    () async {
      final waiting = Completer<ControlMap>(), done = Completer<int?>();
      var cancels = 0;
      final server = WorkbenchControl(
        digest: '0' * 64,
        budget: 3,
        permissions: {'generate', 'models'},
        query: (a, _) => a == 'models' ? waiting.future : Future.value({}),
        prepare: (a) => (
          settings: {'workflow': 'w', 'loras': []},
          start: () => (
            done: done.future,
            cancel: () {
              cancels++;
            },
            preview: () => null,
          ),
        ),
      );
      final job = await server.execute('generate', {
        'request_id': 'valid_123456',
      });
      expect(server.remaining, 2);
      final inFlight = server.execute('models', {});
      server.updateScope(
        permissions: {'generate'},
        denied: {'flow:w:generate'},
        budget: 3,
      );
      expect(cancels, 1);
      expect(server.scopeRevision, 2);
      expect(server.remaining, 2);
      waiting.complete({
        'models': ['private'],
      });
      await expectLater(inFlight, throwsA(isA<ControlError>()));
      await expectLater(
        server.execute('jobs_result', {'job': job['job']}),
        throwsA(isA<ControlError>()),
      );
      server.updateScope(
        permissions: {'generate', 'models'},
        denied: {},
        budget: 1,
      );
      expect(server.remaining, 0);
      await expectLater(
        server.execute('jobs_result', {'job': job['job']}),
        throwsA(isA<ControlError>()),
      );
      expect(server.pinWorkflow('w', 'old'), isTrue);
      expect(server.pinWorkflow('w', 'new'), isFalse);
      done.complete(null);
      await server.close();
    },
  );
  test(
    'optional, switched-off references do not reach native execution; active ones have no default file',
    () {
      WorkflowTemplate build(bool enabled) {
        final template = dual(), g = template.workflowJson;
        g['1000'] = {
          'class_type': 'LoadImage',
          'inputs': {'image': 'not-authorized.png', 'upload': 'image'},
        };
        g['1001'] = {
          'class_type': 'VAEEncode',
          'inputs': {
            'pixels': ['1000', 0],
            'vae': ['1', 2],
          },
        };
        g['1002'] = {
          'class_type': 'ComfySwitchNode',
          'inputs': {
            'switch': enabled,
            'on_true': ['1001', 0],
            'on_false': ['4', 0],
          },
        };
        g['5']['inputs']['latent_image'] = ['1002', 0];
        final manifest = template.toManifestJson();
        (manifest['slots'] as List).add(
          const WorkflowSlot(
            id: 'ref001',
            direction: SlotDirection.input,
            dataType: SlotDataType.image,
            nodeId: '1000',
            field: 'image',
            label: 'Reference',
          ).toJson(),
        );
        return WorkflowTemplate.fromJson(manifest, g);
      }

      final off = build(false);
      expect(controlUnsupportedReason(off), isNull);
      final offPlan = controlExecutableTemplate(off);
      expect(offPlan.workflowJson.containsKey('1000'), isFalse);
      expect(offPlan.workflowJson['1002']['inputs']['on_true'], ['4', 0]);
      expect(offPlan.inputSlots, isEmpty);
      expect(off.workflowJson['1000']['inputs']['image'], 'not-authorized.png');
      final on = build(true), onPlan = controlExecutableTemplate(on);
      expect(controlUnsupportedReason(on), isNull);
      expect(
        onPlan.workflowJson['1000']['inputs']['image'],
        '__ly_reference_required__',
      );
      expect(onPlan.inputSlots.single.id, 'ref001');
      expect(
        ComfyUITextToImage.referenceSlots(
          onPlan,
          onPlan.workflowJson,
        ).single.id,
        'ref001',
      );
    },
  );

  test(
    'MOSS-format embedded LoRA can be preserved, disabled or replaced, preserving shared graph',
    () {
      WorkflowTemplate plan() {
        final w = dual();
        w.workflowJson['943'] = {
          'class_type': 'Lora Loader (LoraManager)',
          'inputs': {
            'model': ['1', 0],
            'loras': {
              '__value__': [
                {'name': 'Synthetic', 'strength': 0.4, 'active': true},
              ],
            },
            'text': '<lora:Synthetic:0.4>',
          },
        };
        w.workflowJson['5']['inputs']['model'] = ['943', 0];
        w.workflowJson['858']['inputs']['model'] = ['943', 0];
        return w;
      }

      Map<String, dynamic> built(String mode, {bool inactive = false}) {
        final candidate = plan();
        if (inactive)
          candidate
                  .workflowJson['943']['inputs']['loras']['__value__'][0]['active'] =
              false;
        final t = controlExecutableTemplate(candidate);
        final normalized = controlNormalizeEmbedded(t, [
          'MOSS/Synthetic.safetensors',
        ], []);
        final edits = controlEmbeddedLoraEdits(t, mode, normalized.edits);
        return ComfyUITextToImage.build(
          ComfyUITextToImageParameters(
            importedWorkflow: t,
            positive: 'p',
            seed: 42,
            width: 832,
            height: 1920,
            steps: 18,
            cfg: 3,
            sampler: 'euler',
            scheduler: 'simple',
            checkpoint: 'model.safetensors',
            workflowLoraEdits: edits,
            loras: mode == 'replace'
                ? [
                    const ComfyUILora(
                      name: 'MOSS/Synthetic.safetensors',
                      workflowNode: '943',
                      modelStrength: 0.65,
                      clipStrength: 0.65,
                    ),
                  ]
                : [],
          ),
        );
      }

      final append = built('append'),
          disable = built('disable_embedded'),
          replace = built('replace');
      expect(extractComfyUINodeLoras(append['943']).single.modelStrength, 0.4);
      expect(extractComfyUINodeLoras(disable['943']), isEmpty);
      expect(disable['943']['inputs']['text'], '');
      expect(
        extractComfyUINodeLoras(replace['943']).single.modelStrength,
        0.65,
      );
      expect(
        extractComfyUINodeLoras(
          built('replace', inactive: true)['943'],
        ).single.modelStrength,
        0.65,
      );
      expect(replace['858']['inputs']['latent_image'], ['5', 0]);
      expect(replace['858']['inputs']['noise_seed'], ['982', 0]);
      expect(
        controlCanonicalLora('Synthetic', [
          'A/Synthetic.safetensors',
          'B/Synthetic.safetensors',
        ]),
        isNull,
      );
      expect(
        controlCanonicalLora('B/Synthetic', [
          'A/Synthetic.safetensors',
          'B/Synthetic.safetensors',
        ]),
        'B/Synthetic.safetensors',
      );
      final t = plan();
      t.workflowJson['943']['inputs']['loras']['__value__'][0]['locked'] = true;
      expect(
        () => controlEmbeddedLoraEdits(t, 'replace', []),
        throwsA(isA<ControlError>()),
      );
    },
  );

  test(
    'native rejection before submission restores reserved quota but keeps request idempotent',
    () async {
      final rejected = Completer<int?>();
      var starts = 0;
      final server = WorkbenchControl(
        digest: '1' * 64,
        budget: 2,
        permissions: {'generate'},
        query: (_, _) async => {},
        prepare: (_) => (
          settings: {'workflow': 'w', 'loras': []},
          start: () {
            starts++;
            return (done: rejected.future, preview: () => null, cancel: () {});
          },
        ),
      );
      const params = {'request_id': 'reject_me'};
      final first = await server.execute('generate', params);
      expect(server.remaining, 1);
      rejected.completeError(const ControlPreflightFailure());
      await Future<void>.delayed(Duration.zero);
      expect(server.remaining, 2);
      expect((await server.execute('generate', params))['job'], first['job']);
      expect(
        (await server.execute('jobs_result', {'job': first['job']}))['error'],
        'generation_rejected_before_submission',
      );
      expect(starts, 1);
      await server.close();
    },
  );

  final directory = Platform.environment['LY_TEST_CAPABILITY_DIRECTORY'];
  if (directory != null)
    test(
      'installed workflow catalogue reports actual capability with no prompt data',
      () {
        final files = Directory(directory)
            .listSync()
            .whereType<File>()
            .where((p) => p.path.endsWith('.json'))
            .toList();
        expect(files, isNotEmpty);
        for (final file in files) {
          final j = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
          final t = WorkflowTemplate.fromJson(j['manifest'], j['api']);
          final reason = controlUnsupportedReason(t);
          if (reason == null) {
            final plan = controlExecutableTemplate(t);
            final refs = ComfyUITextToImage.referenceSlots(
              plan,
              plan.workflowJson,
            );
            print(
              '${t.name}: ${refs.isEmpty ? 'ordinary generation supported' : 'explicit reference required'}, style=${controlFixedSeed(t)}',
            );
          } else {
            print('${t.name}: $reason');
          }
        }
      },
    );
  final target = Platform.environment['LY_TEST_TEMPLATE'];
  if (target != null)
    test(
      'selected locally installed imported template passes eligibility offline',
      () {
        final j =
            jsonDecode(File(target).readAsStringSync()) as Map<String, dynamic>;
        final t = WorkflowTemplate.fromJson(j['manifest'], j['api']);
        expect(controlUnsupportedReason(t), isNull);
        expect(controlFixedSeed(t), isTrue);
        for (final id in ['599', '858']) {
          expect(
            controlSamplerFields(t)[id],
            containsAll(['steps', 'cfg', 'start_at_step', 'end_at_step']),
          );
        }
      },
    );
}
