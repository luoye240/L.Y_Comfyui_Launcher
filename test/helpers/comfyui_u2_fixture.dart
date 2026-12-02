import 'dart:convert';
import 'dart:io';

import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/core/comfyui/comfyui_workflow_import.dart';
import 'package:path/path.dart' as p;

import 'comfyui_fixture.dart';

Map<String, dynamic> u2Node(String type, Map<String, dynamic> inputs) => {
  'class_type': type,
  'inputs': inputs,
};

/// The optional U0 handoff directory lets acceptance use the exact exported graphs.
Map<String, dynamic> u2FixtureGraph(int references) {
  final fixtures = Platform.environment['COMFYUI_U2_FIXTURES'];
  if (fixtures != null) {
    const names = ['text-to-image', 'one-reference', 'two-references'];
    final file = File(
      p.join(fixtures, 'workflows', '${names[references]}.api.json'),
    );
    return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  }
  final graph = ComfyUITextToImage.build(
    ComfyUITextToImageParameters(
      anima: const ComfyUIAnimaModels(
        diffusionModel: 'anima_baseV10.safetensors',
        textEncoder: 'qwen_3_06b_base.safetensors',
        vae: 'qwen_image_vae.safetensors',
      ),
      positive: 'a quiet harbor, dawn light',
      negative: 'watermark',
      seed: 94620,
      width: 832,
      height: 1216,
      cfg: 4,
    ),
  );
  if (references == 0) return graph;
  graph.remove('4');
  graph['10'] = u2Node('LoadImage', {'image': 'placeholder-a.png'});
  graph['5']['inputs']['latent_image'] = ['14', 0];
  graph['14'] = u2Node('VAEEncode', {
    'pixels': [references == 1 ? '10' : '13', 0],
    'vae': ['9', 0],
  });
  if (references == 1) return graph;
  graph['11'] = u2Node('LoadImage', {'image': 'placeholder-b.png'});
  graph['12'] = u2Node('ImageBlend', {
    'image1': ['10', 0],
    'image2': ['11', 0],
    'blend_factor': 0.35,
    'blend_mode': 'normal',
  });
  graph['13'] = u2Node('ImageScale', {
    'image': ['12', 0],
    'width': 832,
    'height': 1216,
  });
  graph['90'] = u2Node('LoadImage', {'image': 'unused.png'});
  graph['91'] = u2Node('PreviewImage', {
    'images': ['90', 0],
  });
  return graph;
}

void u2InstallNodes(ComfyUITestFixture server, {int sizeStep = 16}) {
  server.nodes.addAll({
    for (final name in ['EmptyLatentImage', 'ImageScale'])
      name: {
        for (final field in ['width', 'height'])
          field: [
            'INT',
            {'min': 512, 'max': 1536, 'step': sizeStep},
          ],
      },
    'LoadImage': {
      'image': [<String>[]],
    },
    'ImageBlend': {},
    'VAEEncode': {},
    'ConditioningCombine': {},
    'ComfySwitchNode': {},
    'LoadImageMask': {},
  });
  server.nodes['KSampler']!.addAll({
    'seed': [
      'INT',
      {'min': 0, 'max': 0xffffffff, 'step': 1},
    ],
    'steps': [
      'INT',
      {'min': 1, 'max': 60, 'step': 1},
    ],
    'cfg': [
      'FLOAT',
      {'min': 0, 'max': 12, 'step': 0.1},
    ],
  });
}

WorkflowTemplate u2Bind(
  Map<String, dynamic> graph,
  int references,
  ComfyUITestFixture server, {
  bool omitNegative = false,
  bool omitSize = false,
  List<String> roleNodes = const [],
  String? version,
  int? manifestSizeStep,
}) {
  final definitions = {
    for (final entry in server.nodes.entries)
      entry.key: {
        'input': {'required': entry.value},
      },
  };
  if (manifestSizeStep != null) {
    final type = references == 0 ? 'EmptyLatentImage' : 'ImageScale';
    definitions[type] = {
      'input': {
        'required': {
          for (final field in ['width', 'height'])
            field: [
              'INT',
              {'min': 512, 'max': 1536, 'step': manifestSizeStep},
            ],
        },
      },
    };
  }
  final importer = ComfyUIWorkflowImport(graph, definitions);
  final editable = importer.editableInputs('7').toList();
  ComfyUIWorkflowInput field(String node, String key) =>
      editable.singleWhere((input) => input.node == node && input.field == key);
  final sizeNode = references == 0 ? '4' : '13';
  return importer.bind(
    id: 'workflow-00000000-0000-4000-8000-00000000000$references',
    version: version ?? '1',
    name: 'U2 references $references',
    output: '7',
    mapping: {
      ComfyUIWorkflowField.positive: field('2', 'text'),
      if (!omitNegative) ComfyUIWorkflowField.negative: field('3', 'text'),
      ComfyUIWorkflowField.seed: field('5', 'seed'),
      ComfyUIWorkflowField.steps: field('5', 'steps'),
      ComfyUIWorkflowField.cfg: field('5', 'cfg'),
      ComfyUIWorkflowField.sampler: field('5', 'sampler_name'),
      ComfyUIWorkflowField.scheduler: field('5', 'scheduler'),
      if (references != 1 && !omitSize) ...{
        ComfyUIWorkflowField.width: field(sizeNode, 'width'),
        ComfyUIWorkflowField.height: field(sizeNode, 'height'),
      },
    },
    roleInputs: [for (final node in roleNodes) field(node, 'text')],
  );
}
