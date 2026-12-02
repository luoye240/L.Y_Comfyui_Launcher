import 'dart:convert';

import 'package:dio/dio.dart';

import 'comfyui_api_service.dart';
import 'object_info_parser.dart';
import 'workflow_analyzer.dart';
import 'workflow_template.dart';
import 'workflow_template_manager.dart';
import 'comfyui_workflow_loras.dart';

enum ComfyUIWorkflowField {
  positive,
  negative,
  seed,
  width,
  height,
  steps,
  cfg,
  sampler,
  scheduler,
  checkpoint,
  diffusionModel,
  textEncoder,
  vae,
  imageReview;

  SlotDataType get dataType => switch (this) {
    seed || width || height || steps => SlotDataType.integer,
    cfg => SlotDataType.number,
    imageReview => SlotDataType.boolean,
    sampler ||
    scheduler ||
    checkpoint ||
    diffusionModel ||
    textEncoder ||
    vae => SlotDataType.choice,
    positive || negative => SlotDataType.string,
  };

  Set<String> get keys => switch (this) {
    positive || negative => const {
      'text',
      'prompt',
      'string',
      'value',
      'text_a',
      'text_b',
      'text1',
      'text2',
      'positive',
      'negative',
    },
    seed => const {'seed', 'noise_seed'},
    width => const {'width', 'latent_width', 'image_width'},
    height => const {'height', 'latent_height', 'image_height'},
    steps => const {'steps'},
    cfg => const {'cfg', 'cfg_scale'},
    sampler => const {'sampler_name', 'sampler'},
    scheduler => const {'scheduler'},
    checkpoint => const {'ckpt_name'},
    diffusionModel => const {'unet_name'},
    textEncoder => const {'clip_name'},
    vae => const {'vae_name'},
    imageReview => const {},
  };

  String get parameterKey => switch (this) {
    diffusionModel => 'diffusion_model',
    textEncoder => 'text_encoder',
    imageReview => 'image_review',
    _ => name,
  };

  bool accepts(Object? value) => switch (dataType) {
    SlotDataType.integer => value is int,
    SlotDataType.number => value is num && value.isFinite,
    SlotDataType.boolean => value is bool,
    _ => value is String,
  };
}

bool comfyUIConnection(Object? value) =>
    value is List && value.length == 2 && value[0] is String && value[1] is int;

Map<String, dynamic>? readComfyUIWorkflow(String source) {
  final raw = jsonDecode(source);
  if (raw is! Map<String, dynamic>) {
    throw const FormatException('Expected a ComfyUI JSON object.');
  }
  if (raw['nodes'] is List &&
      (raw['links'] is List || raw.containsKey('version'))) {
    return null;
  }
  final graph = raw['prompt'] is Map<String, dynamic>
      ? raw['prompt'] as Map<String, dynamic>
      : raw;
  verifyComfyUIGraph(graph);
  return graph;
}

void verifyComfyUIGraph(Map<String, dynamic> graph) {
  if (graph.isEmpty || graph.length > 5000) {
    throw const FormatException('The API workflow has an invalid node count.');
  }
  for (final entry in graph.entries) {
    final node = entry.value;
    if (node is! Map<String, dynamic> ||
        node['class_type'] is! String ||
        (node['class_type'] as String).isEmpty ||
        node['inputs'] is! Map<String, dynamic>) {
      throw FormatException('Invalid API workflow node #${entry.key}.');
    }
  }
  final visited = <String>{};
  final open = <String>{};
  void visit(String id) {
    if (visited.contains(id)) return;
    if (!open.add(id)) throw FormatException('Workflow cycle at node #$id.');
    final inputs = (graph[id] as Map)['inputs'] as Map;
    for (final entry in inputs.entries) {
      final value = entry.value;
      if (!comfyUIConnection(value)) continue;
      final link = value as List;
      if (!graph.containsKey(link[0]) || (link[1] as int) < 0) {
        throw FormatException(
          'Broken connection at #$id.${entry.key} → #${link[0]}:${link[1]}.',
        );
      }
      visit(link[0] as String);
    }
    open.remove(id);
    visited.add(id);
  }

  for (final id in graph.keys) {
    visit(id);
  }
}

Map<String, dynamic> comfyUIOutputBranch(
  Map<String, dynamic> graph,
  String output, {
  bool activeSwitchesOnly = false,
  bool omitUndecidedSwitchPaths = false,
}) {
  final selected = <String>{output};
  final pending = [output];
  while (pending.isNotEmpty) {
    final id = pending.removeLast();
    final node = graph[id] as Map;
    final inputs = node['inputs'] as Map;
    Object? selection = inputs['switch'];
    if (comfyUIConnection(selection)) {
      final source = graph[(selection as List).first] as Map;
      if (source['class_type'] == 'PrimitiveBoolean' && selection[1] == 0) {
        selection = source['inputs']['value'];
      }
    }
    final branch =
        activeSwitchesOnly &&
            node['class_type'] == 'ComfySwitchNode' &&
            selection is bool
        ? (selection ? 'on_true' : 'on_false')
        : null;
    for (final entry in inputs.entries) {
      if (branch != null && entry.key != 'switch' && entry.key != branch) {
        continue;
      }
      if (omitUndecidedSwitchPaths &&
          branch == null &&
          node['class_type'] == 'ComfySwitchNode' &&
          (entry.key == 'on_false' || entry.key == 'on_true')) {
        continue;
      }
      final value = entry.value;
      if (!comfyUIConnection(value)) continue;
      final upstream = (value as List).first as String;
      if (selected.add(upstream)) pending.add(upstream);
    }
  }
  return {
    for (final entry in graph.entries)
      if (selected.contains(entry.key)) entry.key: entry.value,
  };
}

Iterable<String> comfyUIInteractiveImageNodes(
  Map<String, dynamic> graph,
  String output,
) => comfyUIOutputBranch(graph, output, activeSwitchesOnly: true).entries
    .where((entry) => entry.value['class_type'] == 'AaaliceImagePicker')
    .map((entry) => entry.key);

/// Only active native image loaders are editable in the workbench.
List<WorkflowSlot> comfyUIReferenceSlots(
  Map<String, dynamic> graph,
  String output, {
  Iterable<WorkflowSlot> declared = const [],
}) {
  final branch = comfyUIOutputBranch(graph, output, activeSwitchesOnly: true);
  final required = comfyUIOutputBranch(
    graph,
    output,
    activeSwitchesOnly: true,
    omitUndecidedSwitchPaths: true,
  );
  final byNode = {
    for (final slot in declared)
      if (slot.field == 'image') slot.nodeId: slot,
  };
  String referenceLabel(String id, Map node) {
    final title = node['_meta']?['title'];
    if (title is String && title.isNotEmpty && title != 'LoadImage') {
      return title;
    }
    for (final consumer in branch.values) {
      for (final input in (consumer['inputs'] as Map).entries) {
        if (comfyUIConnection(input.value) &&
            (input.value as List).first == id) {
          return '${consumer['class_type']}.${input.key}';
        }
      }
    }
    return 'LoadImage';
  }

  return [
    for (final entry in branch.entries)
      if (entry.value['class_type'] == 'LoadImage')
        WorkflowSlot(
          id: byNode[entry.key]?.id ?? 'reference:${entry.key}',
          direction: SlotDirection.input,
          dataType: SlotDataType.image,
          nodeId: entry.key,
          field: 'image',
          label:
              byNode[entry.key]?.label ??
              referenceLabel(entry.key, entry.value as Map),
          required: required.containsKey(entry.key),
        ),
  ];
}

bool _unsupportedImageInput(String type) =>
    (type != 'LoadImage' && type.startsWith('LoadImage')) ||
    type.startsWith('VHS_LoadImage') ||
    type.startsWith('VHS_LoadVideo') ||
    type.startsWith('LoadVideo');

bool comfyUIRoleSlot(WorkflowSlot slot) => slot.id.startsWith('role:');

class ComfyUIWorkflowInput {
  const ComfyUIWorkflowInput(
    this.node,
    this.field,
    this.value,
    this.title,
    this.branch, {
    this.member,
  });

  final String node, field, title, branch;
  final Object value;
  final String? member;
  String get path => member == null ? field : '$field.$member';
  String get id => jsonEncode([node, field, if (member != null) member]);
}

class ComfyUIWorkflowImport {
  ComfyUIWorkflowImport(this.graph, this.definitions)
    : analysis = WorkflowAnalyzer.analyze(graph);

  final Map<String, dynamic> graph;
  final Map<String, dynamic> definitions;
  final WorkflowAnalysisResult analysis;

  static const imageOutputs = {'SaveImage', 'PreviewImage', 'SaveImagePlus'};

  Iterable<AnalyzedNode> get outputs =>
      analysis.nodes.where((node) => imageOutputs.contains(node.classType));

  Map<String, dynamic> inputs(String node) =>
      (graph[node] as Map)['inputs'] as Map<String, dynamic>;
  String nodeType(String node) => (graph[node] as Map)['class_type'] as String;
  String title(String node) =>
      analysis.nodes.firstWhere((item) => item.nodeId == node).title;

  dynamic schema(String node, String key) =>
      definitions[nodeType(node)]?['input']?['required']?[key] ??
      definitions[nodeType(node)]?['input']?['optional']?[key];

  Iterable<ComfyUIWorkflowInput> editableInputs(String output) sync* {
    final branch = comfyUIOutputBranch(graph, output);
    for (final id in branch.keys) {
      for (final entry in inputs(id).entries) {
        final value = entry.value;
        if (!_editableScalar(value)) continue;
        if (value is String && value.trimLeft().startsWith('{')) {
          Map<String, dynamic>? object;
          try {
            final decoded = jsonDecode(value);
            if (decoded is Map<String, dynamic>) object = decoded;
          } on FormatException {
            // A text widget may start with a brace without containing JSON.
          }
          if (object != null) {
            for (final member in object.entries) {
              if (!_editableScalar(member.value)) continue;
              yield ComfyUIWorkflowInput(
                id,
                entry.key,
                member.value as Object,
                title(id),
                '',
                member: member.key,
              );
            }
            continue;
          }
        }
        yield ComfyUIWorkflowInput(
          id,
          entry.key,
          value as Object,
          title(id),
          '',
        );
      }
    }
  }

  bool canMap(ComfyUIWorkflowField field, ComfyUIWorkflowInput input) {
    if (!field.accepts(input.value)) return false;
    final definition = schema(input.node, input.field);
    if (field.dataType == SlotDataType.choice) {
      return input.member == null &&
          (_isChoice(definition) || field.keys.contains(input.field));
    }
    if (field.dataType == SlotDataType.string && _isChoice(definition)) {
      return false;
    }
    return true;
  }

  Map<String, Object> mappingContext(String output, String language) {
    final branch = comfyUIOutputBranch(graph, output);
    final byNode = <String, List<ComfyUIWorkflowInput>>{};
    for (final input in editableInputs(output)) {
      byNode.putIfAbsent(input.node, () => []).add(input);
    }
    return {
      'language': language,
      'output': output,
      'active_nodes': comfyUIOutputBranch(
        graph,
        output,
        activeSwitchesOnly: true,
      ).keys.toList(),
      'settings': [for (final field in ComfyUIWorkflowField.values) field.name],
      'nodes': [
        for (final id in branch.keys)
          {
            'id': id,
            'type': nodeType(id),
            'title': _shortMetadata(title(id), 120),
            if (definitions[nodeType(id)]?['description']
                case final String notes when notes.isNotEmpty)
              'description': _shortMetadata(notes, 140),
            'links': {
              for (final entry in inputs(id).entries)
                if (comfyUIConnection(entry.value)) entry.key: entry.value,
            },
            'editable': [
              for (final input in byNode[id] ?? const <ComfyUIWorkflowInput>[])
                {
                  'input': input.field,
                  if (input.member != null) 'member': input.member,
                  'kind': input.value is int
                      ? 'integer'
                      : input.value is num
                      ? 'number'
                      : input.value is bool
                      ? 'boolean'
                      : (_isChoice(schema(id, input.field))
                            ? 'choice'
                            : 'text'),
                  if (input.value is bool) 'current': input.value,
                },
            ],
          },
      ],
    };
  }

  static bool _editableScalar(Object? value) =>
      value is String || value is bool || value is num;

  static bool _isChoice(Object? definition) =>
      definition is List &&
      definition.isNotEmpty &&
      (definition.first is List || definition.first == 'COMBO');

  static String _shortMetadata(String value, int limit) =>
      value.length <= limit ? value : value.substring(0, limit);

  List<ComfyUIWorkflowInput> candidates(
    ComfyUIWorkflowField field,
    String output,
  ) {
    final branch = comfyUIOutputBranch(graph, output);
    final result = <String, ComfyUIWorkflowInput>{};
    void add(String node, String key, String role) {
      final value = inputs(node)[key];
      if (field.accepts(value)) {
        final item = ComfyUIWorkflowInput(
          node,
          key,
          value as Object,
          title(node),
          role,
        );
        result.putIfAbsent(item.id, () => item);
      }
    }

    if (field == ComfyUIWorkflowField.positive ||
        field == ComfyUIWorkflowField.negative) {
      final lane = field.name;
      for (final id in branch.keys) {
        final start = inputs(id)[lane];
        if (start is String) add(id, lane, '#$id');
        if (!comfyUIConnection(start)) continue;
        final root = (start as List).first as String;
        for (final node in comfyUIOutputBranch(branch, root).keys) {
          final values = inputs(node);
          for (final key in field.keys) {
            if (key == (lane == 'positive' ? 'negative' : 'positive')) continue;
            if (values[key] is String) add(node, key, '#$id → $lane');
          }
        }
      }
    } else {
      for (final id in branch.keys) {
        for (final key in field.keys) {
          final value = inputs(id)[key];
          if (comfyUIConnection(value)) {
            final root = (value as List).first as String;
            for (final upstream in comfyUIOutputBranch(branch, root).keys) {
              for (final sourceKey in {
                ...field.keys,
                'value',
                'int',
                'float',
                'number',
              }) {
                add(upstream, sourceKey, '#$id.$key');
              }
            }
          } else {
            add(id, key, '');
          }
        }
      }
    }
    return result.values.toList(growable: false);
  }

  WorkflowTemplate bind({
    required String id,
    required String version,
    required String name,
    required String output,
    required Map<ComfyUIWorkflowField, ComfyUIWorkflowInput> mapping,
    List<ComfyUIWorkflowInput> roleInputs = const [],
  }) {
    if (!outputs.any((entry) => entry.nodeId == output)) {
      throw const FormatException('Select an image output.');
    }
    final inputs = [...mapping.values, ...roleInputs];
    if (inputs.map((item) => item.id).toSet().length != inputs.length) {
      throw const FormatException('A workflow input may be mapped only once.');
    }
    final editable = editableInputs(output).map((input) => input.id).toSet();
    if (roleInputs.any(
      (input) =>
          !editable.contains(input.id) ||
          !canMap(ComfyUIWorkflowField.positive, input),
    )) {
      throw const FormatException(
        'Select a text field in the output branch for each role.',
      );
    }
    return WorkflowTemplate(
      id: id,
      version: version,
      name: name,
      description: '',
      category: WorkflowCategory.txt2img,
      workflowJson: graph,
      slots: [
        for (final entry in mapping.entries) _slot(entry.key, entry.value),
        for (final input in roleInputs)
          _slot(ComfyUIWorkflowField.positive, input, id: 'role:${input.id}'),
        ...comfyUIReferenceSlots(graph, output),
        WorkflowSlot(
          id: 'output',
          direction: SlotDirection.output,
          dataType: SlotDataType.image,
          nodeId: output,
          field: null,
          label: title(output),
          outputMethod: OutputMethod.httpHistory,
          nodeClass: nodeType(output),
        ),
      ],
    );
  }

  WorkflowSlot _slot(
    ComfyUIWorkflowField field,
    ComfyUIWorkflowInput input, {
    String? id,
  }) {
    final definition = schema(input.node, input.field);
    final options =
        definition is List && definition.length > 1 && definition[1] is Map
        ? definition[1] as Map
        : const {};
    final choices =
        definition is List &&
            definition.isNotEmpty &&
            (definition.first is List || definition.first == 'COMBO')
        ? extractChoiceListFromObjectInfoField(definition)
        : null;
    return WorkflowSlot(
      id: id ?? field.parameterKey,
      direction: SlotDirection.parameter,
      dataType: field.dataType,
      nodeId: input.node,
      field: input.field,
      jsonMember: input.member,
      label: id == null ? input.title : '${input.title}.${input.path}',
      defaultValue: input.value,
      min: input.member != null
          ? (field == ComfyUIWorkflowField.width ||
                    field == ComfyUIWorkflowField.height
                ? 1
                : null)
          : (options['min'] as num?)?.toDouble(),
      max: input.member != null ? null : (options['max'] as num?)?.toDouble(),
      step: input.member != null ? null : (options['step'] as num?)?.toDouble(),
      choices: choices,
    );
  }
}

Future<Map<String, dynamic>> getImportedWorkflowDefinitions(
  ComfyUIApiService api,
  Map<String, dynamic> graph,
) async {
  final classes = graph.values
      .map((node) => (node as Map)['class_type'] as String)
      .toSet();
  final definitions = await Future.wait(
    classes.map((name) async {
      try {
        return await api.getObjectInfo(name);
      } on DioException catch (error) {
        if (error.response?.statusCode == 404) return <String, dynamic>{};
        rethrow;
      }
    }),
  );
  return {for (final result in definitions) ...result};
}

void validateImportedWorkflow(
  Map<String, dynamic> graph,
  Map<String, dynamic> definitions, {
  String? output,
  bool allowUnselectedReferences = false,
}) {
  verifyComfyUIGraph(graph);
  final active = output == null
      ? graph
      : comfyUIOutputBranch(graph, output, activeSwitchesOnly: true);
  for (final entry in graph.entries) {
    final node = entry.value as Map;
    final type = node['class_type'] as String;
    final input = node['inputs'] as Map;
    final prefix = '#${entry.key} ($type)';
    final spec = definitions[type];
    if (spec is! Map) {
      throw FormatException('$prefix is missing from this ComfyUI instance.');
    }
    final pendingImage = allowUnselectedReferences && type == 'LoadImage';
    if (active.containsKey(entry.key) && _unsupportedImageInput(type)) {
      throw FormatException(
        '$prefix is an unsupported reference image loader.',
      );
    }
    if (type == 'LoadImage' &&
        !pendingImage &&
        (input['image'] is! String ||
            (input['image'] as String).trim().isEmpty)) {
      throw FormatException('$prefix.image is required.');
    }
    if (type == 'LoadImage' && !pendingImage) {
      final options = extractChoiceListFromObjectInfoField(
        spec['input']?['required']?['image'],
      );
      if (options == null || !options.contains(input['image'])) {
        throw FormatException(
          '$prefix.image is unavailable in this ComfyUI instance.',
        );
      }
    }
    if (input['batch_size'] case final num batch when batch != 1) {
      throw FormatException('$prefix batch_size must be 1.');
    }
    final required = spec['input']?['required'];
    final optional = spec['input']?['optional'];
    if (required is Map) {
      for (final key in required.keys) {
        if (pendingImage && key == 'image') continue;
        final definition = required[key];
        if (definition is List &&
            definition.length >= 2 &&
            definition.first == 'COMFY_AUTOGROW_V3' &&
            definition[1] is Map) {
          final template = definition[1]['template'];
          final minimum = template is Map ? template['min'] as int? ?? 0 : 0;
          final count = input.keys
              .whereType<String>()
              .where((name) => name.startsWith('$key.'))
              .length;
          if (count >= minimum) continue;
        }
        if (!input.containsKey(key) || input[key] == null) {
          throw FormatException('$prefix.$key is required.');
        }
      }
    }
    for (final field in input.entries) {
      if (pendingImage && field.key == 'image') continue;
      final value = field.value;
      if (comfyUIConnection(value)) {
        final link = value as List;
        final source = graph[link[0]] as Map;
        final outputs = definitions[source['class_type']]?['output'];
        if (outputs is List && (link[1] as int) >= outputs.length) {
          throw FormatException(
            '$prefix.${field.key} refers to missing output #${link[0]}:${link[1]}.',
          );
        }
        continue;
      }
      final shape =
          (required is Map ? required[field.key] : null) ??
          (optional is Map ? optional[field.key] : null);
      if (shape is! List || shape.isEmpty) continue;
      if (shape.first is List || shape.first == 'COMBO') {
        final choices = extractChoiceListFromObjectInfoField(shape);
        if (choices != null && value is String && !choices.contains(value)) {
          throw FormatException('$prefix.${field.key}: $value is unavailable.');
        }
      }
      if (value is num && shape.length > 1 && shape[1] is Map) {
        final bounds = shape[1] as Map;
        if (!value.isFinite ||
            (bounds['min'] is num && value < (bounds['min'] as num)) ||
            (bounds['max'] is num && value > (bounds['max'] as num))) {
          throw FormatException(
            '$prefix.${field.key} is outside the supported range.',
          );
        }
      }
    }
  }
}

Map<String, dynamic> buildImportedComfyUIWorkflow(
  WorkflowTemplate template,
  Map<String, Object> parameters, {
  Iterable<ComfyUIWorkflowLoraEdit> loraEdits = const [],
  Iterable<ComfyUIWorkflowLoraAddition> loraAdditions = const [],
}) {
  final graph = WorkflowTemplateManager().buildExecutableWorkflow(
    template: template,
    paramValues: parameters,
  );
  final branch = comfyUIOutputBranch(graph, template.outputSlots.single.nodeId);
  applyComfyUIWorkflowLoraEdits(template, branch, loraEdits);
  applyComfyUIWorkflowLoraAdditions(branch, loraAdditions);
  return branch;
}
