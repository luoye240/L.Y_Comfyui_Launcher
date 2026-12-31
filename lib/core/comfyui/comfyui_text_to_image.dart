import 'dart:math';

import 'package:dio/dio.dart';

import 'comfyui_api_service.dart';
import 'comfyui_workflow_import.dart';
import 'comfyui_workflow_loras.dart';
import 'object_info_parser.dart';
import 'workflow_node_validator.dart';
import 'workflow_template.dart';
import 'workflow_template_manager.dart';

typedef ComfyUISamplerNodeInfo = ({
  String nodeId,
  String label,
  Map<String, dynamic> inputs,
});

bool _isComfyUISamplerNode(Map<dynamic, dynamic> node) {
  final type = (node['class_type'] as String? ?? '').trim();
  if (type == 'KSampler' ||
      type == 'KSamplerAdvanced' ||
      type == 'SamplerCustom' ||
      type == 'SamplerCustomAdvanced') {
    return true;
  }
  if (type.toLowerCase().contains('ksampler')) return true;
  final inputs = node['inputs'];
  if (inputs is! Map) return false;
  return inputs.containsKey('sampler_name') ||
      (inputs.containsKey('steps') && inputs.containsKey('cfg'));
}

/// Returns active sampler nodes in topological execution order (upstream -> downstream).
List<ComfyUISamplerNodeInfo> comfyUIOrderedSamplerNodes(
  Map<String, dynamic> graph,
  String outputNodeId,
) {
  if (!graph.containsKey(outputNodeId)) return const [];
  final activeBranch = comfyUIOutputBranch(
    graph,
    outputNodeId,
    activeSwitchesOnly: true,
  );
  final visited = <String>{};
  final visiting = <String>{};
  final postOrder = <String>[];

  void visit(String id) {
    if (!visited.add(id)) return;
    if (!visiting.add(id)) return;
    final rawNode = activeBranch[id];
    if (rawNode is Map) {
      final rawInputs = rawNode['inputs'];
      if (rawInputs is Map) {
        final upstreamIds = <String>[];
        for (final value in rawInputs.values) {
          if (comfyUIConnection(value)) {
            final src = (value as List).first;
            if (src is String && activeBranch.containsKey(src)) {
              upstreamIds.add(src);
            }
          }
        }
        upstreamIds.sort((a, b) {
          final na = int.tryParse(a);
          final nb = int.tryParse(b);
          if (na != null && nb != null) return na.compareTo(nb);
          return a.compareTo(b);
        });
        for (final src in upstreamIds) {
          visit(src);
        }
      }
      postOrder.add(id);
    }
    visiting.remove(id);
  }

  visit(outputNodeId);
  final result = <ComfyUISamplerNodeInfo>[];
  for (final id in postOrder) {
    final node = activeBranch[id];
    if (node is! Map || !_isComfyUISamplerNode(node)) continue;
    final rawMeta = node['_meta'];
    final title = rawMeta is Map ? rawMeta['title'] as String? : null;
    final type = node['class_type'] as String? ?? id;
    final label = title != null && title.trim().isNotEmpty
        ? title.trim()
        : type;
    final inputs = (node['inputs'] as Map? ?? const {}).cast<String, dynamic>();
    result.add((nodeId: id, label: label, inputs: inputs));
  }
  return result;
}

class ComfyUIPromptRole {
  const ComfyUIPromptRole({
    required this.id,
    required this.name,
    required this.text,
    this.slotId,
  });

  final String id, name, text;
  final String? slotId;

  factory ComfyUIPromptRole.fromJson(Map<String, dynamic> json) =>
      ComfyUIPromptRole(
        id: json['id'] as String,
        name: json['name'] as String,
        text: json['text'] as String,
        slotId: json['slot'] as String?,
      );

  Map<String, String> toJson() => {
    'id': id,
    'name': name,
    'text': text,
    if (slotId case final slot?) 'slot': slot,
  };
}

String comfyUIEffectivePositive(
  String positive,
  Iterable<ComfyUIPromptRole> roles, {
  required bool append,
}) => append
    ? [
        positive,
        ...roles.map((role) => role.text),
      ].where((text) => text.trim().isNotEmpty).join('\n')
    : positive;

/// One entry in the ordered model and CLIP LoRA chain.
/// Local presentation metadata. Never inserted into ComfyUI node inputs.
class LoraGroupStamp {
  const LoraGroupStamp(
    this.id,
    this.name,
    this.color,
    this.count,
    this.model,
    this.clip, {
    this.resume,
  });
  final String id, name;
  final int color, count;
  final double model, clip;
  final bool? resume;

  LoraGroupStamp paused(bool? previous) =>
      LoraGroupStamp(id, name, color, count, model, clip, resume: previous);
  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'color': color,
    'count': count,
    'model': model,
    'clip': clip,
    if (resume != null) 'resume': resume!,
  };
  static LoraGroupStamp? read(Object? data) {
    if (data case {
      'id': final String id,
      'name': final String name,
      'color': final int color,
      'count': final int count,
      'model': final num model,
      'clip': final num clip,
    }) {
      if (id.isNotEmpty && name.trim().isNotEmpty && count > 0) {
        return LoraGroupStamp(
          id,
          name,
          color,
          count,
          model.toDouble(),
          clip.toDouble(),
          resume: data['resume'] is bool ? data['resume'] as bool : null,
        );
      }
    }
    return null;
  }
}

class ComfyUILora {
  const ComfyUILora({
    required this.name,
    this.modelStrength = 1,
    this.clipStrength = 1,
    this.workflowNode,
    this.active = true,
    this.linkWeights = true,
    this.group,
    this.sha256,
  });

  final String name;
  final double modelStrength;
  final double clipStrength;
  final String? workflowNode;
  final bool active;
  final bool linkWeights;
  final LoraGroupStamp? group;
  final String? sha256;

  Map<String, Object> toJson() => {
    'name': name,
    'model_strength': modelStrength,
    'clip_strength': clipStrength,
    if (workflowNode case final node?) 'workflow_node': node,
    if (!active) 'active': false,
    if (!linkWeights) 'link_weights': false,
    if (group != null) 'preset_group': group!.toJson(),
    if (sha256 case final hash? when hash.trim().isNotEmpty)
      'sha256': hash.trim(),
  };

  factory ComfyUILora.fromJson(Map<String, dynamic> json) => ComfyUILora(
    name: json['name'] as String,
    modelStrength: (json['model_strength'] as num).toDouble(),
    clipStrength: (json['clip_strength'] as num).toDouble(),
    workflowNode: json['workflow_node'] as String?,
    active: json['active'] != false,
    linkWeights: json['link_weights'] != false,
    group: LoraGroupStamp.read(json['preset_group']),
    sha256: (json['sha256'] as String?)?.trim(),
  );
}

/// The three independently loaded files in an Anima workflow.
class ComfyUIAnimaModels {
  const ComfyUIAnimaModels({
    required this.diffusionModel,
    required this.textEncoder,
    required this.vae,
  });

  final String diffusionModel;
  final String textEncoder;
  final String vae;

  Map<String, String> toJson() => {
    'diffusion_model': diffusionModel,
    'text_encoder': textEncoder,
    'vae': vae,
  };

  factory ComfyUIAnimaModels.fromJson(Map<String, dynamic> json) =>
      ComfyUIAnimaModels(
        diffusionModel: json['diffusion_model'] as String,
        textEncoder: json['text_encoder'] as String,
        vae: json['vae'] as String,
      );
}

/// The preset and prompts resolved to fixed values for this submission.
class ComfyUITextToImageParameters {
  ComfyUITextToImageParameters({
    this.checkpoint,
    this.anima,
    this.importedWorkflow,
    this.imageReview,
    required this.positive,
    required this.seed,
    this.negative = '',
    this.width = 1024,
    this.height = 1024,
    this.steps = 20,
    this.cfg = 7,
    this.sampler = 'euler',
    this.scheduler = 'normal',
    Iterable<ComfyUILora> loras = const [],
    Iterable<ComfyUIWorkflowLoraEdit> workflowLoraEdits = const [],
    Iterable<ComfyUIPromptRole> roles = const [],
    this.appendRoles = false,
    Map<String, String> referenceImages = const {},
    Map<String, Map<String, Object?>> samplerOverrides = const {},
    Iterable<String> usedBlockIds = const [],
  }) : loras = List.unmodifiable(loras),
       workflowLoraEdits = List.unmodifiable(workflowLoraEdits),
       roles = List.unmodifiable(roles),
       referenceImages = Map.unmodifiable(referenceImages),
       usedBlockIds = List.unmodifiable(
         usedBlockIds.map((id) => id.trim()).where((id) => id.isNotEmpty),
       ),
       samplerOverrides = Map.unmodifiable({
         for (final entry in samplerOverrides.entries)
           entry.key: Map<String, Object?>.unmodifiable(entry.value),
       });

  final String? checkpoint;
  final ComfyUIAnimaModels? anima;
  final WorkflowTemplate? importedWorkflow;
  final bool? imageReview;
  final String positive;
  final String negative;
  final int seed;
  final int width;
  final int height;
  final int steps;
  final double cfg;
  final String sampler;
  final String scheduler;
  final List<ComfyUILora> loras;
  final List<ComfyUIWorkflowLoraEdit> workflowLoraEdits;
  final List<ComfyUIPromptRole> roles;
  final bool appendRoles;
  final Map<String, String> referenceImages;
  final Map<String, Map<String, Object?>> samplerOverrides;
  final List<String> usedBlockIds;

  static bool canAppendRoles(WorkflowTemplate? template) =>
      template == null ||
      (template.parameterSlots.any((slot) => slot.id == 'positive') &&
          !template.parameterSlots.any(comfyUIRoleSlot));

  String get effectivePositive => comfyUIEffectivePositive(
    positive,
    roles,
    append: appendRoles && canAppendRoles(importedWorkflow),
  );

  Map<String, Object> _slotValues() => {
    if (checkpoint case final name?) 'checkpoint': name,
    'positive': effectivePositive,
    'negative': negative,
    'seed': seed,
    'width': width,
    'height': height,
    'steps': steps,
    'cfg': cfg,
    'sampler': sampler,
    'scheduler': scheduler,
    if (imageReview case final enabled?) 'image_review': enabled,
    if (anima case final models?) ...models.toJson(),
  };

  Map<String, Object> toJson() => {
    ..._slotValues(),
    'positive': positive,
    if (roles.isNotEmpty) 'roles': roles.map((role) => role.toJson()).toList(),
    if (appendRoles) 'append_roles': true,
    if (referenceImages.isNotEmpty) 'reference_images': referenceImages,
    if (samplerOverrides.isNotEmpty) 'sampler_overrides': samplerOverrides,
    if (usedBlockIds.isNotEmpty) 'used_block_ids': usedBlockIds,
    'loras': loras.map((lora) => lora.toJson()).toList(),
    if (workflowLoraEdits.isNotEmpty)
      'workflow_lora_edits': workflowLoraEdits
          .map((edit) => edit.toJson())
          .toList(),
    if (importedWorkflow case final workflow?)
      'workflow_snapshot': {
        'manifest': workflow.toManifestJson(),
        'api': workflow.workflowJson,
      },
  };

  factory ComfyUITextToImageParameters.fromJson(Map<String, dynamic> json) =>
      ComfyUITextToImageParameters(
        checkpoint: json['checkpoint'] as String?,
        imageReview: json['image_review'] as bool?,
        appendRoles: json['append_roles'] == true,
        roles: (json['roles'] as List? ?? const [])
            .cast<Map<String, dynamic>>()
            .map(ComfyUIPromptRole.fromJson),
        referenceImages: (json['reference_images'] as Map? ?? const {})
            .cast<String, String>(),
        importedWorkflow: switch (json['workflow_snapshot']) {
          final Map<String, dynamic> snapshot => WorkflowTemplate.fromJson(
            snapshot['manifest'] as Map<String, dynamic>,
            snapshot['api'] as Map<String, dynamic>,
          ),
          _ => null,
        },
        anima: json['diffusion_model'] == null
            ? null
            : ComfyUIAnimaModels.fromJson(json),
        positive: json['positive'] as String,
        negative: json['negative'] as String,
        seed: json['seed'] as int,
        width: json['width'] as int,
        height: json['height'] as int,
        steps: json['steps'] as int,
        cfg: (json['cfg'] as num).toDouble(),
        sampler: json['sampler'] as String,
        scheduler: json['scheduler'] as String,
        loras: (json['loras'] as List).cast<Map<String, dynamic>>().map(
          ComfyUILora.fromJson,
        ),
        workflowLoraEdits: ComfyUIWorkflowLoraEdit.readList(
          json['workflow_lora_edits'],
        ),
        usedBlockIds: (json['used_block_ids'] as List? ?? const [])
            .whereType<String>(),
        samplerOverrides: {
          for (final entry
              in (json['sampler_overrides'] as Map? ?? const {}).entries)
            if (entry.key is String && entry.value is Map)
              entry.key as String: (entry.value as Map).cast<String, Object?>(),
        },
      );
}

class ComfyUIWorkflowValidationException implements Exception {
  const ComfyUIWorkflowValidationException(this.field, this.detail);

  final String field;
  final String detail;

  @override
  String toString() => '$field: $detail';
}

/// Workbench text-to-image workflows using ComfyUI's API-format native nodes.
class ComfyUITextToImage {
  static const _output = '7';
  static const template = WorkflowTemplate(
    id: 'native-text-to-image',
    name: 'Text to image',
    description: 'Single image from a checkpoint with optional ordered LoRAs.',
    version: '1.0.0',
    category: WorkflowCategory.txt2img,
    isBuiltin: true,
    slots: [
      WorkflowSlot(
        id: 'checkpoint',
        direction: SlotDirection.parameter,
        dataType: SlotDataType.choice,
        nodeId: '1',
        field: 'ckpt_name',
        label: 'Checkpoint',
        required: true,
      ),
      WorkflowSlot(
        id: 'positive',
        direction: SlotDirection.parameter,
        dataType: SlotDataType.string,
        nodeId: '2',
        field: 'text',
        label: 'Positive prompt',
      ),
      WorkflowSlot(
        id: 'negative',
        direction: SlotDirection.parameter,
        dataType: SlotDataType.string,
        nodeId: '3',
        field: 'text',
        label: 'Negative prompt',
      ),
      WorkflowSlot(
        id: 'width',
        direction: SlotDirection.parameter,
        dataType: SlotDataType.integer,
        nodeId: '4',
        field: 'width',
        label: 'Width',
        min: 16,
        max: 16384,
        step: 16,
      ),
      WorkflowSlot(
        id: 'height',
        direction: SlotDirection.parameter,
        dataType: SlotDataType.integer,
        nodeId: '4',
        field: 'height',
        label: 'Height',
        min: 16,
        max: 16384,
        step: 16,
      ),
      WorkflowSlot(
        id: 'seed',
        direction: SlotDirection.parameter,
        dataType: SlotDataType.integer,
        nodeId: '5',
        field: 'seed',
        label: 'Seed',
        min: 0,
        required: true,
      ),
      WorkflowSlot(
        id: 'steps',
        direction: SlotDirection.parameter,
        dataType: SlotDataType.integer,
        nodeId: '5',
        field: 'steps',
        label: 'Steps',
        min: 1,
        max: 10000,
      ),
      WorkflowSlot(
        id: 'cfg',
        direction: SlotDirection.parameter,
        dataType: SlotDataType.number,
        nodeId: '5',
        field: 'cfg',
        label: 'CFG',
        min: 0,
        max: 100,
      ),
      WorkflowSlot(
        id: 'sampler',
        direction: SlotDirection.parameter,
        dataType: SlotDataType.choice,
        nodeId: '5',
        field: 'sampler_name',
        label: 'Sampler',
      ),
      WorkflowSlot(
        id: 'scheduler',
        direction: SlotDirection.parameter,
        dataType: SlotDataType.choice,
        nodeId: '5',
        field: 'scheduler',
        label: 'Scheduler',
      ),
      WorkflowSlot(
        id: 'image',
        direction: SlotDirection.output,
        dataType: SlotDataType.image,
        nodeId: _output,
        label: 'Image',
        outputMethod: OutputMethod.httpHistory,
        nodeClass: 'SaveImage',
      ),
    ],
    workflowJson: {
      '1': {
        'class_type': 'CheckpointLoaderSimple',
        'inputs': <String, dynamic>{},
      },
      '2': {
        'class_type': 'CLIPTextEncode',
        'inputs': {
          'clip': ['1', 1],
        },
      },
      '3': {
        'class_type': 'CLIPTextEncode',
        'inputs': {
          'clip': ['1', 1],
        },
      },
      '4': {
        'class_type': 'EmptyLatentImage',
        'inputs': {'batch_size': 1},
      },
      '5': {
        'class_type': 'KSampler',
        'inputs': {
          'model': ['1', 0],
          'positive': ['2', 0],
          'negative': ['3', 0],
          'latent_image': ['4', 0],
          'denoise': 1.0,
        },
      },
      '6': {
        'class_type': 'VAEDecode',
        'inputs': {
          'samples': ['5', 0],
          'vae': ['1', 2],
        },
      },
      _output: {
        'class_type': 'SaveImage',
        'inputs': {
          'images': ['6', 0],
          'filename_prefix': 'ComfyUI-workbench',
        },
      },
    },
  );

  static final animaTemplate = WorkflowTemplate(
    id: 'anima-text-to-image',
    name: 'Anima text to image',
    description:
        'Single image from native Anima loaders with optional ordered LoRAs.',
    version: '1.0.0',
    category: WorkflowCategory.txt2img,
    isBuiltin: true,
    slots: List.unmodifiable([
      const WorkflowSlot(
        id: 'diffusion_model',
        direction: SlotDirection.parameter,
        dataType: SlotDataType.choice,
        nodeId: '1',
        field: 'unet_name',
        label: 'Diffusion model',
        required: true,
      ),
      const WorkflowSlot(
        id: 'text_encoder',
        direction: SlotDirection.parameter,
        dataType: SlotDataType.choice,
        nodeId: '8',
        field: 'clip_name',
        label: 'Text encoder',
        required: true,
      ),
      const WorkflowSlot(
        id: 'vae',
        direction: SlotDirection.parameter,
        dataType: SlotDataType.choice,
        nodeId: '9',
        field: 'vae_name',
        label: 'VAE',
        required: true,
      ),
      ...template.slots.where((slot) => slot.id != 'checkpoint'),
    ]),
    workflowJson: Map.unmodifiable({
      ...template.workflowJson,
      '1': const {
        'class_type': 'UNETLoader',
        'inputs': {'weight_dtype': 'default'},
      },
      '6': const {
        'class_type': 'VAEDecode',
        'inputs': {
          'samples': ['5', 0],
          'vae': ['9', 0],
        },
      },
      '8': const {
        'class_type': 'CLIPLoader',
        'inputs': {'type': 'stable_diffusion', 'device': 'default'},
      },
      '9': const {'class_type': 'VAELoader', 'inputs': <String, dynamic>{}},
    }),
  );

  static WorkflowTemplate templateFor(ComfyUITextToImageParameters params) =>
      params.importedWorkflow ??
      (params.anima == null ? template : animaTemplate);

  static bool validDimension(int value, WorkflowSlot slot) =>
      value > 0 &&
      value %
              (slot.field == 'resolution_json' && slot.jsonMember == slot.id
                  ? 8
                  : 16) ==
          0 &&
      fitsNumericSlot(value, slot);

  static bool fitsNumericSlot(num value, WorkflowSlot slot) =>
      value.isFinite &&
      (slot.min == null || value >= slot.min!) &&
      (slot.max == null || value <= slot.max!) &&
      alignsWithStep(value, slot.step);

  static bool alignsWithStep(num value, num? step) {
    if (step == null || step <= 0) return true;
    final units = value / step;
    return units.isFinite && (units - units.roundToDouble()).abs() < 0.000001;
  }

  static int randomSeed(WorkflowSlot slot) {
    final step = max(1, slot.step?.ceil() ?? 1);
    final first = ((slot.min ?? 0) / step).ceil();
    final limit = min(
      slot.max ?? (first * step + 0xffffffff),
      first * step + 0xffffffff,
    );
    final last = (limit / step).floor();
    if (last < first) {
      throw const ComfyUIWorkflowValidationException(
        'seed',
        'no valid random seed',
      );
    }
    return (first + Random.secure().nextInt(last - first + 1)) * step;
  }

  static List<WorkflowSlot> referenceSlots(
    WorkflowTemplate? template,
    Map<String, dynamic> graph,
  ) => template == null
      ? const []
      : comfyUIReferenceSlots(
          graph,
          template.outputSlots.single.nodeId,
          declared: template.inputSlots,
        );

  static Map<String, dynamic> build(ComfyUITextToImageParameters params) {
    final selected = templateFor(params);
    final values = params._slotValues();
    final roleSlots = selected.parameterSlots
        .where(comfyUIRoleSlot)
        .map((slot) => slot.id)
        .toSet();
    for (final role in params.roles) {
      final slotId = role.slotId;
      if (slotId == null || !roleSlots.contains(slotId)) continue;
      if (values.containsKey(slotId)) {
        throw ComfyUIWorkflowValidationException(
          slotId,
          'assign only one role to this input',
        );
      }
      values[slotId] = role.text;
    }
    for (final slot in selected.parameterSlots) {
      final value = values[slot.id];
      if (slot.id == 'width' || slot.id == 'height') {
        if (!validDimension(value as int, slot)) {
          throw ComfyUIWorkflowValidationException(
            slot.id,
            'invalid resolution or alignment for this node: $value',
          );
        }
      } else if (value is num && !fitsNumericSlot(value, slot)) {
        throw ComfyUIWorkflowValidationException(
          slot.id,
          'out of range or step: $value',
        );
      } else if (value is String &&
          slot.dataType == SlotDataType.choice &&
          value.trim().isEmpty) {
        throw ComfyUIWorkflowValidationException(
          slot.id,
          'select an available value',
        );
      }
    }
    if (params.importedWorkflow case final workflow?) {
      final branch = buildImportedComfyUIWorkflow(
        workflow,
        values,
        loraEdits: params.workflowLoraEdits,
        loraAdditions: [
          for (final lora in params.loras)
            if (lora.active)
              (
                node: lora.workflowNode,
                name: lora.name,
                model: lora.modelStrength,
                clip: lora.clipStrength,
              ),
        ],
      );
      for (final entry in params.samplerOverrides.entries) {
        final node = branch[entry.key];
        if (node is! Map) continue;
        final rawInputs = node['inputs'];
        if (rawInputs is! Map) continue;
        final inputs = rawInputs.cast<String, dynamic>();
        for (final field in entry.value.entries) {
          final key = field.key;
          final val = field.value;
          if (val == null || key == 'random_seed') continue;
          if (key == 'seed') {
            final seedKey = inputs.containsKey('noise_seed')
                ? 'noise_seed'
                : (inputs.containsKey('seed') ? 'seed' : null);
            if (seedKey != null && inputs[seedKey] is! List) {
              inputs[seedKey] = val;
            }
          } else if (key == 'sampler') {
            final samplerKey = inputs.containsKey('sampler_name')
                ? 'sampler_name'
                : (inputs.containsKey('sampler') ? 'sampler' : null);
            if (samplerKey != null && inputs[samplerKey] is! List) {
              inputs[samplerKey] = val;
            }
          } else if (inputs.containsKey(key) && inputs[key] is! List) {
            inputs[key] = val;
          }
        }
      }
      return branch;
    }
    if ((params.checkpoint == null) == (params.anima == null)) {
      throw const ComfyUIWorkflowValidationException(
        'model',
        'select a checkpoint or an Anima model set',
      );
    }
    final graph = WorkflowTemplateManager().buildExecutableWorkflow(
      template: selected,
      paramValues: values,
    );
    List<Object> model = ['1', 0];
    final split = params.anima != null;
    List<Object> clip = split ? ['8', 0] : ['1', 1];
    final firstLora = split ? 10 : 8;
    var inserted = 0;
    for (final (index, lora) in params.loras.indexed) {
      if (!lora.active) continue;
      if (lora.name.trim().isEmpty) {
        throw ComfyUIWorkflowValidationException(
          'loras[$index].name',
          'is required',
        );
      }
      _checkRange('loras[$index].modelStrength', lora.modelStrength, -100, 100);
      _checkRange('loras[$index].clipStrength', lora.clipStrength, -100, 100);
      final node = '${firstLora + inserted++}';
      graph[node] = {
        'class_type': 'LoraLoader',
        'inputs': {
          'model': model,
          'clip': clip,
          'lora_name': lora.name,
          'strength_model': lora.modelStrength,
          'strength_clip': lora.clipStrength,
        },
      };
      model = [node, 0];
      clip = [node, 1];
    }
    graph['2']['inputs']['clip'] = clip;
    graph['3']['inputs']['clip'] = clip;
    graph['5']['inputs']['model'] = model;
    return graph;
  }

  static Future<void> validateInstance(
    ComfyUIApiService api,
    Map<String, dynamic> graph,
    ComfyUITextToImageParameters params, {
    bool allowUnselectedReferences = false,
  }) async {
    if (params.importedWorkflow != null) {
      final output = params.importedWorkflow!.outputSlots.single.nodeId;
      final interactive = comfyUIInteractiveImageNodes(graph, output).toList();
      if (interactive.isNotEmpty) {
        throw ComfyUIWorkflowValidationException(
          interactive.map((id) => '#$id').join(', '),
          'The selected branch needs an interactive image picker. Turn off its image review switch in the workflow settings before running here.',
        );
      }
      final definitions = await getImportedWorkflowDefinitions(api, graph);
      validateImportedWorkflow(
        graph,
        definitions,
        output: output,
        allowUnselectedReferences: allowUnselectedReferences,
      );
      for (final slot in params.importedWorkflow!.parameterSlots) {
        if (slot.jsonMember != null) continue;
        final node = graph[slot.nodeId] as Map;
        final value = node['inputs'][slot.field];
        final spec = definitions[node['class_type']]?['input'];
        final shape =
            spec?['required']?[slot.field] ?? spec?['optional']?[slot.field];
        _validateStep(slot.id, value, shape);
      }
      return;
    }
    final types = extractWorkflowNodeTypes(graph);
    final definitions = await Future.wait(
      types.map((type) async {
        try {
          return await api.getObjectInfo(type);
        } on DioException catch (error) {
          if (error.response?.statusCode == 404) return <String, dynamic>{};
          rethrow;
        }
      }),
    );
    final info = <String, dynamic>{
      for (final definition in definitions) ...definition,
    };
    final missing = findMissingWorkflowNodeTypes(
      workflow: graph,
      objectInfo: info,
    );
    if (missing.isNotEmpty) {
      throw ComfyUIWorkflowValidationException('nodes', missing.join(', '));
    }
    dynamic requiredInput(String node, String input) =>
        info[node]['input']?['required']?[input];
    void choice(String node, String input, String field, String value) {
      final choices = extractChoiceListFromObjectInfoField(
        requiredInput(node, input),
      );
      if (choices == null || !choices.contains(value)) {
        throw ComfyUIWorkflowValidationException(
          field,
          '"$value" is unavailable in $node.$input',
        );
      }
    }

    void validateBounds(String node, String input, String field, num value) {
      final definition = requiredInput(node, input);
      if (definition is List && definition.length > 1 && definition[1] is Map) {
        final constraints = definition[1] as Map;
        _validateStep(field, value, definition);
        _checkRange(
          field,
          value,
          constraints['min'] as num?,
          constraints['max'] as num?,
        );
      }
    }

    final values = params._slotValues();
    for (final slot in templateFor(params).parameterSlots) {
      final value = values[slot.id];
      final node = graph[slot.nodeId]['class_type'] as String;
      if (value is num) {
        validateBounds(node, slot.field!, slot.id, value);
      } else if (slot.dataType == SlotDataType.choice) {
        choice(node, slot.field!, slot.id, value as String);
      }
    }
    if (params.anima != null) {
      choice('UNETLoader', 'weight_dtype', 'weight_dtype', 'default');
      choice('CLIPLoader', 'type', 'text_encoder_type', 'stable_diffusion');
    }
    for (final (index, lora) in params.loras.indexed) {
      if (!lora.active) continue;
      choice('LoraLoader', 'lora_name', 'loras[$index].name', lora.name);
      validateBounds(
        'LoraLoader',
        'strength_model',
        'loras[$index].modelStrength',
        lora.modelStrength,
      );
      validateBounds(
        'LoraLoader',
        'strength_clip',
        'loras[$index].clipStrength',
        lora.clipStrength,
      );
    }
  }

  static void _validateStep(String id, Object? value, Object? shape) {
    if (const {'width', 'height', 'seed', 'steps', 'cfg'}.contains(id) &&
        value is num &&
        shape is List &&
        shape.length > 1 &&
        shape[1] is Map &&
        !alignsWithStep(value, (shape[1] as Map)['step'] as num?)) {
      throw ComfyUIWorkflowValidationException(
        id,
        'does not match the current node step: $value',
      );
    }
  }

  static void _checkRange(String field, num value, num? minimum, num? maximum) {
    if (!value.isFinite ||
        (minimum != null && value < minimum) ||
        (maximum != null && value > maximum)) {
      throw ComfyUIWorkflowValidationException(field, 'out of range: $value');
    }
  }
}
