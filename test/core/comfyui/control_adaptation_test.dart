import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/core/comfyui/comfyui_text_to_image.dart';
import 'package:nai_launcher/core/comfyui/control_workflows.dart';
import 'package:nai_launcher/core/comfyui/workbench_control.dart';
import 'package:nai_launcher/core/comfyui/workflow_template.dart';

Map<String, dynamic> _type(
  String module,
  List<String> outputs,
  Map<String, dynamic> required,
) => {
  'python_module': module,
  'output': outputs,
  'input': {'required': required},
};
WorkflowTemplate _local({bool wei = false, bool effect = false}) {
  final original = ComfyUITextToImage.template;
  final graph =
      jsonDecode(jsonEncode(original.workflowJson)) as Map<String, dynamic>;
  final manifest = original.toManifestJson();
  final slots = <Map<String, dynamic>>[
    for (final s in original.slots) s.toJson(),
  ];
  manifest['id'] = 'structural-local-workflow';
  manifest['slots'] = slots;
  final values = {
    'positive': 'private preset text',
    'negative': '',
    'steps': 18,
    'width': 1024,
    'height': 1024,
    'cfg': 3.0,
    'seed': 0,
    'sampler': 'euler',
    'scheduler': 'simple',
    'checkpoint': 'local/model.safetensors',
  };
  for (final s in slots.where((s) => s['direction'] == 'parameter')) {
    graph[s['node_id']]['inputs'][s['field']] = values[s['id']];
  }
  if (wei) {
    graph['2'] = {
      'class_type': 'WeiLinPromptUIWithoutLora',
      'inputs': {
        'positive': 'private preset text',
        'auto_random': true,
        'random_template': 'do-not-share/private.txt',
        'opt_clip': ['1', 1],
      },
    };
    graph['5']['inputs']['positive'] = ['2', 1];
    slots.singleWhere((s) => s['id'] == 'positive')['field'] = 'positive';
  } else {
    graph['40'] = {
      'class_type': 'Seed (rgthree)',
      'inputs': {'seed': -1},
    };
    graph['5']['inputs']['seed'] = ['40', 0];
    slots.singleWhere((s) => s['id'] == 'seed')['node_id'] = '40';
    graph['41'] = {
      'class_type': 'SkipLayerGuidanceDiTSimple',
      'inputs': {
        'model': ['1', 0],
        'double_layers': '',
        'single_layers': '4, 8',
        'start_percent': 0.0,
        'end_percent': 0.5,
      },
    };
    graph['5']['inputs']['model'] = ['41', 0];
  }
  if (effect) {
    graph['70'] = {
      'class_type': 'easy cleanGpuUsed',
      'inputs': {
        'anything': ['6', 0],
      },
    };
    graph[original.outputSlots.single.nodeId]['inputs']['images'] = ['70', 0];
  }
  return WorkflowTemplate.fromJson(manifest, graph);
}

Map<String, dynamic> _defs(WorkflowTemplate t) => {
  for (final n in t.workflowJson.values)
    n['class_type']: {
      'output': ['*', '*', '*'],
      'input': {'required': {}},
    },
  'Seed (rgthree)': _type(
    'custom_nodes.rgthree-comfy',
    ['INT'],
    {
      'seed': [
        'INT',
        {'min': -1125899906842624, 'max': 1125899906842624},
      ],
    },
  ),
  'SkipLayerGuidanceDiTSimple': _type(
    'comfy_extras.nodes_slg',
    ['MODEL'],
    {
      'model': ['MODEL'],
      'start_percent': [
        'FLOAT',
        {'min': 0, 'max': 1},
      ],
      'end_percent': [
        'FLOAT',
        {'min': 0, 'max': 1},
      ],
    },
  ),
  'WeiLinPromptUIWithoutLora': _type(
    'custom_nodes.WeiLin-Comfyui-Tools',
    ['STRING', 'CONDITIONING', 'CLIP'],
    {
      'positive': ['STRING'],
      'auto_random': ['BOOLEAN'],
    },
  ),
};

void main() {
  test(
    'proof requires a separate locally approved declaration, blocks stale graph and typed definitions',
    () {
      final t = _local(), defs = _defs(t), digest = controlWorkflowDigest(t);
      final r = inspectControlAdaptation(t, defs);
      expect(
        r.state,
        'review_required',
        reason: r.diagnostics.map((d) => d.code).join(','),
      );
      final d = r.declaration!;
      expect(
        d.rules,
        containsAll([
          'rgthree_seed_requires_nonnegative_request_seed',
          'slg_bounded_literal_layers',
        ]),
      );
      expect(
        r.publicDescriptor().keys,
        unorderedEquals([
          'nodeCount',
          'outputCount',
          'samplerCount',
          'referenceCount',
          'hasBranchSwitch',
          'hasInteractiveReview',
          'hasLocalFiles',
          'hasOtherEffects',
          'hasUnrecognizedNodes',
        ]),
      );
      expect(jsonEncode(r.publicDescriptor()), isNot(contains('private')));
      expect(controlUnsupportedReason(r.candidate!), 'unsupported_node_type');
      expect(controlUnsupportedReason(t), 'unsupported_node_type');
      final copy = ControlAdaptationDeclaration.fromJson(d.toJson());
      final plan = compileControlAdaptation(t, defs, copy);
      expect(controlUnsupportedReason(plan, mode: 'text'), isNull);
      expect(controlFixedSeed(plan, mode: 'text'), isTrue);
      expect(plan.workflowJson['40']['inputs']['seed'], 0);
      expect(t.workflowJson['40']['inputs']['seed'], -1);
      expect(controlWorkflowDigest(t), digest);
      final altered = {
        ...defs,
        'Seed (rgthree)': {
          ...defs['Seed (rgthree)'] as Map,
          'output_name': ['NEW'],
        },
      };
      expect(
        () => compileControlAdaptation(t, altered, copy),
        throwsA(isA<ControlError>()),
      );
      expect(
        () => ControlAdaptationDeclaration.fromJson({
          ...d.toJson(),
          'mode': 'image',
        }),
        throwsFormatException,
      );
      t.workflowJson['41']['inputs']['end_percent'] = 0.7;
      expect(
        () => compileControlAdaptation(t, defs, copy),
        throwsA(isA<ControlError>()),
      );
    },
  );
  test(
    'WeiLin becomes static text without random template data; unsupported modes and module aliases reject',
    () {
      final t = _local(wei: true), defs = _defs(t);
      final r = inspectControlAdaptation(t, defs);
      expect(
        r.state,
        'review_required',
        reason: r.diagnostics.map((d) => d.code).join(','),
      );
      final compiled = compileControlAdaptation(t, defs, r.declaration!);
      final input = compiled.workflowJson['2']['inputs'] as Map;
      expect(input['auto_random'], isFalse);
      expect(input.containsKey('random_template'), isFalse);
      expect(input['opt_clip'], ['1', 1]);
      expect(compiled.workflowJson['5']['inputs']['positive'], ['2', 1]);
      expect(t.workflowJson['2']['inputs']['auto_random'], isTrue);
      expect(
        inspectControlAdaptation(
          t,
          defs,
          mode: 'image',
        ).diagnostics.single.code,
        'no_active_reference_for_image_mode',
      );
      expect(
        inspectControlAdaptation(t, {
          ...defs,
          'WeiLinPromptUIWithoutLora': {
            ...defs['WeiLinPromptUIWithoutLora'] as Map,
            'python_module': 'third_party_alias',
          },
        }).state,
        'blocked',
      );
    },
  );
  test('cache clearing is never adapted or bypassed', () {
    final t = _local(effect: true);
    final r = inspectControlAdaptation(t, _defs(t));
    expect(r.state, 'blocked');
    expect(r.declaration, isNull);
    expect(r.candidate, isNull);
    expect(
      r.diagnostics.any(
        (d) =>
            d.code == 'adaptation_side_effect_blocked' &&
            d.node == '70' &&
            d.blocking,
      ),
      isTrue,
    );
    expect(r.publicDescriptor()['hasOtherEffects'], isTrue);
    expect(t.workflowJson['70']['class_type'], 'easy cleanGpuUsed');
  });
}
