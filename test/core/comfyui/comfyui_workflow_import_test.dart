import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/core/comfyui/comfyui_lora_previews.dart';
import 'package:nai_launcher/core/comfyui/comfyui_workflow_import.dart';

Map<String, dynamic> workflowNode(String type, Map<String, dynamic> inputs) => {
  'class_type': type,
  'inputs': inputs,
};

void main() {
  test(
    'selecting one branch applies only mapped fields and retains its LoRA chain',
    () {
      final api = <String, dynamic>{
        '1': workflowNode('CLIPTextEncode', {'text': 'positive'}),
        '2': workflowNode('CLIPTextEncode', {'text': 'negative'}),
        '3': workflowNode('KSampler', {
          'steps': 19,
          'seed': 7,
          'positive': ['1', 0],
          'negative': ['2', 0],
        }),
        '4': workflowNode('KSampler', {
          'steps': 10,
          'seed': 9,
          'latent_image': ['3', 0],
          'model': ['5', 0],
        }),
        '5': workflowNode('LoraLoader', {
          'lora_name': r'first\style.safetensors',
          'strength_model': 0.7,
        }),
        '6': workflowNode('VAEDecode', {
          'samples': ['4', 0],
        }),
        '7': workflowNode('SaveImage', {
          'images': ['6', 0],
          'filename_prefix': 'original',
        }),
        '8': workflowNode('PreviewImage', {
          'images': ['6', 0],
        }),
      };
      final frozen = jsonEncode(api);
      expect(readComfyUIWorkflow('{"nodes":[],"links":[]}'), isNull);
      final unwrapped = readComfyUIWorkflow(
        jsonEncode({'prompt': api, 'client_id': 'source'}),
      )!;
      expect(unwrapped, api);
      final importer = ComfyUIWorkflowImport(unwrapped, {});
      expect(importer.outputs.map((item) => item.nodeId), ['7', '8']);
      final steps = importer.candidates(ComfyUIWorkflowField.steps, '7');
      expect(steps.map((input) => input.node), ['3', '4']);
      expect(
        importer.candidates(ComfyUIWorkflowField.positive, '7').single.value,
        'positive',
      );
      final template = importer.bind(
        id: 'id',
        version: '1',
        name: 'Two samplers',
        output: '7',
        mapping: {ComfyUIWorkflowField.steps: steps.last},
      );
      final built = buildImportedComfyUIWorkflow(template, {'steps': 12});
      expect(built['3'], api['3']);
      expect(built['4']['inputs']['steps'], 12);
      expect(built['4']['inputs']['latent_image'], ['3', 0]);
      expect(built['5'], api['5']);
      expect(built['7'], api['7']);
      expect(built.containsKey('8'), isFalse);
      expect(jsonEncode(unwrapped), frozen);
    },
  );

  test('a connected seed is mapped to its upstream input', () {
    final graph = <String, dynamic>{
      'a': workflowNode('Primitive', {'value': 42}),
      'b': workflowNode('KSampler', {
        'seed': ['a', 0],
      }),
      'c': workflowNode('SaveImage', {
        'images': ['b', 0],
      }),
    };
    final candidate = ComfyUIWorkflowImport(
      graph,
      {},
    ).candidates(ComfyUIWorkflowField.seed, 'c').single;
    expect(candidate.node, 'a');
    expect(candidate.field, 'value');
    expect(candidate.value, 42);
    expect(candidate.branch, '#b.seed');
  });

  test(
    'invalid inputs and dependencies identify their exact node before submission',
    () {
      final graph = <String, dynamic>{
        '7': workflowNode('SaveImage', {
          'images': ['6', 0],
        }),
      };
      expect(
        () => verifyComfyUIGraph(graph),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('#7.images'),
          ),
        ),
      );
      graph['6'] = workflowNode('MissingDecoder', {});
      final definitions = {
        'SaveImage': {
          'input': {
            'required': {
              'images': ['IMAGE'],
            },
          },
        },
      };
      expect(
        () => validateImportedWorkflow(graph, definitions),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('#6 (MissingDecoder)'),
          ),
        ),
      );
      expect(
        () => validateImportedWorkflow(
          {
            '6': workflowNode('LoadImage', {'image': 'required.png'}),
          },
          {'LoadImage': {}},
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('#6 (LoadImage).image is unavailable'),
          ),
        ),
      );
      expect(
        () => validateImportedWorkflow({
          '7': workflowNode('SaveImage', {}),
        }, definitions),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('#7 (SaveImage).images'),
          ),
        ),
      );
    },
  );

  test(
    'LoRA covers match exact loader paths and ambiguous entries are ignored',
    () {
      final previews = ComfyUILoraPreviews('http://127.0.0.1:8188');
      final results = previews.match(
        [
          r'one\shared.safetensors',
          'two/shared.safetensors',
          'three/shared.safetensors',
          'none.safetensors',
          'ambiguous.safetensors',
          'offsite.safetensors',
        ],
        [
          {
            'folder': 'one',
            'file_path': 'C:/loras/one/shared.safetensors',
            'model_name': 'One',
            'preview_url': '/api/lm/previews?path=one',
          },
          {
            'folder': 'two',
            'file_path': r'C:\loras\two\shared.safetensors',
            'model_name': 'Two',
            'preview_url': '/api/lm/previews?path=two',
          },
          {'folder': '', 'file_path': 'C:/loras/none.safetensors'},
          {'folder': '', 'file_path': 'C:/loras/ambiguous.safetensors'},
          {'folder': '', 'file_path': 'D:/loras/ambiguous.safetensors'},
          {
            'folder': '',
            'file_path': 'D:/loras/offsite.safetensors',
            'preview_url': 'https://example.com/out.png',
          },
        ],
      );
      expect(
        results[r'one\shared.safetensors']!.cover!.queryParameters['path'],
        'one',
      );
      expect(
        results['two/shared.safetensors']!.cover!.queryParameters['path'],
        'two',
      );
      expect(results['three/shared.safetensors'], isNull);
      expect(results['none.safetensors']!.cover, isNull);
      expect(results['ambiguous.safetensors'], isNull);
      expect(results['offsite.safetensors']!.cover, isNull);
    },
  );
}
