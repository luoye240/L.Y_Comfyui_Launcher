import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/core/comfyui/comfyui_workflow_import.dart';
import 'package:nai_launcher/core/comfyui/comfyui_workflow_loras.dart';
import 'package:nai_launcher/core/comfyui/comfyui_text_to_image.dart';
import 'package:nai_launcher/core/comfyui/workflow_template.dart';

void main() {
  test(
    'model-only fallback inserts an ordered LoRA chain on the selected sampler',
    () {
      final branch = <String, dynamic>{
        '1': {'class_type': 'UNETLoader', 'inputs': <String, Object>{}},
        '2': {
          'class_type': 'KSampler',
          'inputs': {
            'model': ['1', 0],
            'seed': 5,
          },
        },
        '3': {
          'class_type': 'KSampler',
          'inputs': {
            'model': ['1', 0],
            'seed': 9,
          },
        },
      };
      expect(comfyUIWorkflowLoraTargets(branch).map((target) => target.node), [
        '2',
        '3',
      ]);
      applyComfyUIWorkflowLoraAdditions(branch, [
        (node: '2', name: 'art/a.safetensors', model: .9, clip: .4),
        (node: '2', name: 'photo/a.safetensors', model: .7, clip: .3),
      ]);
      expect(branch['2']['inputs'], {
        'model': ['5', 0],
        'seed': 5,
      });
      expect(branch['3']['inputs']['model'], ['1', 0]);
      expect(branch['4']['inputs'], {
        'model': ['1', 0],
        'lora_name': 'art/a.safetensors',
        'strength_model': .9,
      });
      expect(branch['5']['class_type'], 'LoraLoaderModelOnly');
      expect(branch['5']['inputs'], {
        'model': ['4', 0],
        'lora_name': 'photo/a.safetensors',
        'strength_model': .7,
      });
    },
  );

  test('preserves original groups and changes only the bound LoRA weight', () {
    final graph = <String, dynamic>{
      'base': {'class_type': 'CheckpointLoaderSimple', 'inputs': {}},
      'stack': {
        'class_type': 'Lora Stacker (LoraManager)',
        'inputs': {
          'loras': [
            {
              'name': 'same-name',
              'strength': 0.60,
              'active': false,
              'locked': true,
              'other': 'keep',
            },
          ],
        },
      },
      'empty': {
        'class_type': 'Lora Loader (LoraManager)',
        'inputs': {
          'model': ['base', 0],
          'clip': ['base', 1],
          'loras': <Object>[],
        },
      },
      'loader': {
        'class_type': 'Lora Loader (LoraManager)',
        'inputs': {
          'model': ['empty', 0],
          'clip': ['empty', 1],
          'lora_stack': ['stack', 0],
          'loras': {
            '__value__': [
              {
                'name': 'same-name',
                'strength': .60,
                'active': true,
                'custom': {'nested': true},
              },
              {
                'name': 'same-name',
                'strength': .80,
                'clipStrength': .12,
                'active': false,
              },
            ],
            'other': 'unchanged',
          },
        },
      },
      'output': {
        'class_type': 'PreviewImage',
        'inputs': {
          'images': ['loader', 0],
        },
      },
    };
    final template = WorkflowTemplate(
      id: 'imported',
      version: '2',
      name: 'Workflow',
      description: '',
      workflowJson: graph,
      slots: const [
        WorkflowSlot(
          id: 'image',
          direction: SlotDirection.output,
          dataType: SlotDataType.image,
          nodeId: 'output',
          label: 'Output',
        ),
      ],
    );
    final groups = comfyUIWorkflowLoraGroups(graph);
    expect(groups.map((group) => group.node), ['stack', 'empty', 'loader']);
    expect(groups.first.entries.single.locked, isTrue);
    expect(groups[1].entries, isEmpty);
    expect(groups.last.entries.first.clip, isNull);
    expect(groups.last.entries.last.active, isFalse);
    expect(buildImportedComfyUIWorkflow(template, {}), graph);
    final edit = ComfyUIWorkflowLoraEdit(
      templateId: template.id,
      version: template.version,
      key: groups.last.entries.first.key,
      clip: .3,
    );
    final ignored = [
      ComfyUIWorkflowLoraEdit(
        templateId: template.id,
        version: '1',
        key: groups.last.entries.last.key,
        model: .4,
      ),
      ComfyUIWorkflowLoraEdit(
        templateId: template.id,
        version: template.version,
        key: groups.first.entries.single.key,
        model: .4,
      ),
    ];
    final parameters = ComfyUITextToImageParameters.fromJson(
      ComfyUITextToImageParameters(
        importedWorkflow: template,
        positive: 'test',
        seed: 1,
        workflowLoraEdits: [edit, ...ignored],
      ).toJson(),
    );
    final patched = ComfyUITextToImage.build(parameters);
    final loras = patched['loader']['inputs']['loras'] as Map;
    expect(loras['other'], 'unchanged');
    final list = loras['__value__'] as List;
    expect(list.first, {
      'name': 'same-name',
      'strength': .60,
      'active': true,
      'custom': {'nested': true},
      'clipStrength': .3,
    });
    expect(list.last, graph['loader']['inputs']['loras']['__value__'][1]);
    expect(patched, containsPair('stack', graph['stack']));
    expect(patched, containsPair('empty', graph['empty']));
    expect(
      graph['loader']['inputs']['loras']['__value__'][0],
      isNot(contains('clipStrength')),
    );
  });

  test('retains dynamic LoRA connection and marks model-only branch', () {
    final graph = <String, dynamic>{
      'external': {'class_type': 'Source', 'inputs': {}},
      'model': {'class_type': 'NunchakuFluxDiTLoader', 'inputs': {}},
      'mixed': {
        'class_type': 'Lora Loader (LoraManager)',
        'inputs': {
          'loras': ['external', 0],
          'model': ['model', 0],
          'clip': ['external', 1],
        },
      },
    };
    final group = comfyUIWorkflowLoraGroups(graph).single;
    expect(group.entries, isEmpty);
    expect(group.source, 'external');
    expect(group.modelOnly, isTrue);
  });

  test('applies active toggles, removals, node titles, and inactive additions safely', () {
    final graph = <String, dynamic>{
      'base': {'class_type': 'CheckpointLoaderSimple', 'inputs': {}},
      '72': {
        'class_type': 'Lora Loader (LoraManager)',
        '_meta': {'title': 'Lora堆_1'},
        'inputs': {
          'model': ['base', 0],
          'clip': ['base', 1],
          'loras': {
            '__value__': [
              {'name': 'first', 'strength': 1.0, 'clipStrength': 1.0, 'active': true},
              {'name': 'second', 'strength': 0.8, 'clipStrength': 0.5, 'active': false},
              {'name': 'third', 'strength': 0.6, 'clipStrength': 0.6, 'active': true},
            ],
          },
        },
      },
      '243': {
        'class_type': 'Lora Loader (LoraManager)',
        '_meta': {'title': 'Lora堆_2'},
        'inputs': {
          'model': ['72', 0],
          'clip': ['72', 1],
          'loras': {'__value__': <Object>[]},
        },
      },
      'out': {
        'class_type': 'PreviewImage',
        'inputs': {
          'images': ['243', 0],
        },
      },
    };
    expect(comfyUIWorkflowNodeTitle(graph, '72'), 'Lora堆_1');
    expect(comfyUIWorkflowNodeLabel(graph, '243', 'Lora Loader (LoraManager)'), '#243 · Lora堆_2');

    final template = WorkflowTemplate(
      id: 'moss-test',
      version: '1',
      name: 'MOSS',
      description: '',
      workflowJson: graph,
      slots: const [
        WorkflowSlot(
          id: 'image',
          direction: SlotDirection.output,
          dataType: SlotDataType.image,
          nodeId: 'out',
          label: 'Output',
        ),
      ],
    );

    final groups = comfyUIWorkflowLoraGroups(graph);
    final firstKey = groups.first.entries[0].key;
    final secondKey = groups.first.entries[1].key;
    final thirdKey = groups.first.entries[2].key;

    final params = ComfyUITextToImageParameters.fromJson(
      ComfyUITextToImageParameters(
        importedWorkflow: template,
        positive: 'p',
        seed: 1,
        workflowLoraEdits: [
          ComfyUIWorkflowLoraEdit(
            templateId: template.id,
            version: template.version,
            key: firstKey,
            removed: true,
          ),
          ComfyUIWorkflowLoraEdit(
            templateId: template.id,
            version: template.version,
            key: secondKey,
            active: true,
            model: 0.9,
          ),
          ComfyUIWorkflowLoraEdit(
            templateId: template.id,
            version: template.version,
            key: thirdKey,
            active: false,
          ),
        ],
        loras: const [
          ComfyUILora(
            name: 'added/disabled.safetensors',
            workflowNode: '243',
            active: false,
          ),
          ComfyUILora(
            name: 'added/enabled.safetensors',
            workflowNode: '243',
            modelStrength: 0.75,
            clipStrength: 0.5,
            active: true,
          ),
        ],
      ).toJson(),
    );

    final built = ComfyUITextToImage.build(params);
    final node72Loras = built['72']['inputs']['loras']['__value__'] as List;
    expect(node72Loras, hasLength(2));
    expect(node72Loras[0]['name'], 'second');
    expect(node72Loras[0]['active'], isTrue);
    expect(node72Loras[0]['strength'], 0.9);
    expect(node72Loras[1]['name'], 'third');
    expect(node72Loras[1]['active'], isFalse);

    final node243Loras = built['243']['inputs']['loras']['__value__'] as List;
    expect(node243Loras.map((item) => item['name']), ['added/enabled']);
  });

  test('extracts <lora:...> tags and cleans prompt delimiters', () {
    final extracted = extractComfyUIPromptLoras(
      '1girl, <lora:style/ink_v1.safetensors:0.8:0.6>, solo, <lora:detail:0.5>, masterpiece',
    );
    expect(extracted.cleanedPrompt, '1girl, solo, masterpiece');
    expect(extracted.loras.map((l) => (l.name, l.modelStrength, l.clipStrength)), [
      ('style/ink_v1.safetensors', 0.8, 0.6),
      ('detail', 0.5, 0.5),
    ]);
  });

  test('extracts LoRAs from LoraManager and rgthree graph nodes', () {
    final loras = [
      ...extractComfyUINodeLoras({
        'class_type': 'Lora Stacker (LoraManager)',
        'inputs': {
          'loras': [
            {'name': 'a_lora', 'strength': 0.75, 'clipStrength': 0.5, 'active': true},
            {'name': 'b_lora', 'strength': 0.4, 'active': false},
          ],
        },
      }),
      ...extractComfyUINodeLoras({
        'class_type': 'Power Lora Loader (rgthree)',
        'inputs': {
          'lora_1': {'on': true, 'lora': 'rg_active.safetensors', 'strength': 0.6},
          'lora_2': {'on': false, 'lora': 'rg_off.safetensors', 'strength': 1.0},
        },
      }),
    ];
    expect(loras.map((l) => (l.name, l.modelStrength, l.clipStrength)), [
      ('a_lora', 0.75, 0.5),
      ('rg_active.safetensors', 0.6, 0.6),
    ]);
  });

  test('does not misclassify Lora Stacker as modelOnly when consumers are missing or routed via Reroute', () {
    final graph = <String, dynamic>{
      'ckpt': {'class_type': 'CheckpointLoaderSimple', 'inputs': {}},
      'stacker_isolated': {
        'class_type': 'Lora Stacker (LoraManager)',
        'inputs': {
          'loras': [
            {'name': 'iso_lora', 'strength': 0.8, 'clipStrength': 0.7, 'active': true},
          ],
        },
      },
      'reroute': {
        'class_type': 'Reroute',
        'inputs': {'': ['stacker_isolated', 0]},
      },
      'loader': {
        'class_type': 'Lora Loader (LoraManager)',
        'inputs': {
          'model': ['ckpt', 0],
          'clip': ['ckpt', 1],
          'lora_stack': ['reroute', 0],
          'loras': {'__value__': <Object>[]},
        },
      },
      'standalone_stacker': {
        'class_type': 'Lora Stacker (LoraManager)',
        'inputs': {
          'loras': [
            {'name': 'stack_only', 'strength': 0.9, 'clipStrength': 0.85, 'active': true},
          ],
        },
      },
    };
    final groups = comfyUIWorkflowLoraGroups(graph);
    final isolated = groups.singleWhere((g) => g.node == 'stacker_isolated');
    final standalone = groups.singleWhere((g) => g.node == 'standalone_stacker');
    expect(isolated.modelOnly, isFalse);
    expect(standalone.modelOnly, isFalse);
  });

  test(
    'syncs LoraManager inputs.text when template LoRAs are removed, toggled, or replaced by additions',
    () {
      final graph = <String, dynamic>{
        'base': {'class_type': 'CheckpointLoaderSimple', 'inputs': {}},
        '943': {
          'class_type': 'Lora Loader (LoraManager)',
          'inputs': {
            'model': ['base', 0],
            'text':
                '<lora:old_removed:0.60> <lora:old_disabled:0.50> <lora:old_kept:0.40>',
            'loras': {
              '__value__': [
                {
                  'name': 'old_removed',
                  'strength': '0.60',
                  'clipStrength': '0.60',
                  'active': true,
                },
                {
                  'name': 'old_disabled',
                  'strength': '0.50',
                  'clipStrength': '0.50',
                  'active': true,
                },
                {
                  'name': 'old_kept',
                  'strength': '0.40',
                  'clipStrength': '0.40',
                  'active': true,
                },
              ],
            },
          },
        },
        'out': {
          'class_type': 'PreviewImage',
          'inputs': {
            'images': ['943', 0],
          },
        },
      };
      final template = WorkflowTemplate(
        id: 'moss-sync',
        version: '1',
        name: 'MOSS',
        description: '',
        workflowJson: graph,
        slots: const [
          WorkflowSlot(
            id: 'image',
            direction: SlotDirection.output,
            dataType: SlotDataType.image,
            nodeId: 'out',
            label: 'Output',
          ),
        ],
      );
      final groups = comfyUIWorkflowLoraGroups(graph);
      final entries = groups.single.entries;
      final params = ComfyUITextToImageParameters(
        importedWorkflow: template,
        positive: 'p',
        seed: 1,
        workflowLoraEdits: [
          ComfyUIWorkflowLoraEdit(
            templateId: template.id,
            version: template.version,
            key: entries[0].key,
            removed: true,
          ),
          ComfyUIWorkflowLoraEdit(
            templateId: template.id,
            version: template.version,
            key: entries[1].key,
            active: false,
          ),
        ],
        loras: const [
          ComfyUILora(
            name: r'MOSS Image\new_style.safetensors',
            workflowNode: '943',
            modelStrength: 0.75,
            clipStrength: 0.75,
            active: true,
          ),
          ComfyUILora(
            name: r'MOSS Image\off_style.safetensors',
            workflowNode: '943',
            modelStrength: 0.3,
            active: false,
          ),
        ],
      );

      final built = ComfyUITextToImage.build(params);
      final text = built['943']['inputs']['text'] as String;
      expect(text, isNot(contains('old_removed')));
      expect(text, isNot(contains('old_disabled')));
      expect(text, isNot(contains('off_style')));
      expect(text, '<lora:old_kept:0.40> <lora:new_style:0.75>');
    },
  );
}
