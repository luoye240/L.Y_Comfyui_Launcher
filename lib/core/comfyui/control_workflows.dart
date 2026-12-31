/// External clients override *literal fields* of explicitly supported nodes.
/// The graph and its connections remain local; the client cannot supply either.
library;

import 'dart:convert';

import 'comfyui_text_to_image.dart';
import 'comfyui_workflow_import.dart';
import 'comfyui_workflow_loras.dart';
import 'workbench_control.dart';
import 'workflow_template.dart';

part 'control_astra_profile.dart';
part 'control_adaptation.dart';

const controlSamplerTypes = {'KSampler', 'KSamplerAdvanced'};
const _pureTypes = {
  ...controlSamplerTypes,
  'VAEDecode',
  'VAELoader',
  'CLIPLoader',
  'DualCLIPLoader',
  'UNETLoader',
  'CheckpointLoaderSimple',
  'CLIPTextEncode',
  'EmptyLatentImage',
  'EmptySD3LatentImage',
  'SeedNode',
  'PrimitiveInt',
  'PrimitiveString',
  'PrimitiveFloat',
  'PrimitiveBoolean',
  'ModelSamplingAuraFlow',
  'ModelSamplingDiscrete',
  'ModelSamplingSD3',
  'ModelAttentionBackend',
  'Lora Loader (LoraManager)',
  'Lora Stacker (LoraManager)',
  'LoraLoader',
  'LoraLoaderModelOnly',
  'StringConcatenate',
  'CR Text',
  'CR Prompt Text',
  'CR Text Concatenate',
  'JoinStringMulti',
  'PrimitiveStringMultiline',
  'ConditioningZeroOut',
  'ResolutionPreset',
  'LatentUpscaleBy',
  'ComfySwitchNode',
  'LoadImage',
  'VAEEncode',
  'PreviewImage',
  'SaveImage',
  'SaveImageWebsocket',
};
const _slotFields = <String, Set<String>>{
  'positive': {'text', 'value', 'prompt'},
  'negative': {'text', 'value', 'prompt'},
  'steps': {'steps', 'value'},
  'cfg': {'cfg', 'value'},
  'seed': {'seed', 'noise_seed', 'value'},
  'sampler': {'sampler_name', 'sampler'},
  'scheduler': {'scheduler'},
  'width': {'width', 'latent_width', 'resolution_json'},
  'height': {'height', 'latent_height', 'resolution_json'},
  'checkpoint': {'ckpt_name'},
  'diffusion_model': {'unet_name'},
  'text_encoder': {'clip_name'},
  'vae': {'vae_name'},
};
bool isControlBuiltin(WorkflowTemplate t) =>
    identical(t, ComfyUITextToImage.template) ||
    identical(t, ComfyUITextToImage.animaTemplate);

String controlWorkflowDigest(WorkflowTemplate t) =>
    WorkbenchControl.fingerprintJson([t.toManifestJson(), t.workflowJson]);

// A desktop grant trusts one immutable, already imported graph. It does
// not grant the caller a raw graph, an upload path or arbitrary input keys.
final _desktopPlans = Expando<bool>();
bool controlDesktopSeed(WorkflowTemplate t) =>
    isControlBuiltin(t) || t.parameterSlots.any((s) => s.id == 'seed');

/// Project only the selected output. Preserve active switch wiring and
/// strip inactive branches and local reference filenames before submission.
WorkflowTemplate controlExecutableTemplate(
  WorkflowTemplate t, {
  String? mode,
  bool desktop = false,
}) {
  if (_desktopPlans[t] == true) return t;
  if (_adaptationApproved[t] case final approved?) {
    requireControl(
      mode == null || mode == approved.mode,
      'unsupported_workflow_mode',
    );
    return t;
  }
  final astra = controlGptAstraProfile(t);
  if (!astra && mode != null)
    throw const ControlError('unsupported_workflow_mode');
  if (isControlBuiltin(t)) return t;
  if (_astraProjected[t] case final projected?) {
    requireControl(
      mode == null || mode == projected,
      'unsupported_workflow_mode',
    );
    return t;
  }
  final effectiveMode = mode ?? 'text';
  if (astra) t = _astraProject(t, effectiveMode);
  requireControl(
    t.outputSlots.length == 1 && !t.requiresMask,
    'input_or_output_not_supported',
  );
  final output = t.outputSlots.single.nodeId;
  final selected = comfyUIOutputBranch(
    t.workflowJson,
    output,
    activeSwitchesOnly: true,
  );
  requireControl(
    selected.isNotEmpty && (desktop || selected.length <= 256),
    'unsupported_graph',
  );
  final branch = jsonDecode(jsonEncode(selected)) as Map<String, dynamic>;
  for (final entry in branch.entries) {
    final node = entry.value as Map;
    final i = node['inputs'] as Map;
    if (node['class_type'] == 'ComfySwitchNode') {
      final switchValue = i['switch'];
      Object? value = switchValue;
      if (comfyUIConnection(switchValue)) {
        final source = branch[switchValue[0]];
        if (source?['class_type'] == 'PrimitiveBoolean' &&
            switchValue[1] == 0) {
          value = source['inputs']['value'];
        }
      }
      if (value is! bool)
        throw ControlError('unresolved_workflow_switch', node: entry.key);
      final active = i[value == true ? 'on_true' : 'on_false'];
      if (active == null)
        throw ControlError('unresolved_workflow_switch', node: entry.key);
      i['on_true'] = active;
      i['on_false'] = active;
    }
    if (node['class_type'] == 'LoadImage') {
      // This is intentionally unusable until native upload replaces it.
      i['image'] = '__ly_reference_required__';
      i.remove('upload');
    }
    if (node['class_type'] == 'SaveImage')
      i['filename_prefix'] = 'ComfyUI-workbench';
  }
  verifyComfyUIGraph(branch);
  final fixedSlots = <WorkflowSlot>[];
  for (final s in t.slots) {
    if (!branch.containsKey(s.nodeId)) continue;
    if (s.direction == SlotDirection.input) {
      requireControl(
        branch[s.nodeId]['class_type'] == 'LoadImage' && s.field == 'image',
        'unsupported_input_type',
      );
    }
    if (s.id == 'image_review' &&
        branch[s.nodeId]['class_type'] == 'ComfySwitchNode' &&
        s.field == 'switch')
      continue;
    if (s.id == 'checkpoint' &&
        s.field == 'unet_name' &&
        branch[s.nodeId]['class_type'] == 'UNETLoader') {
      fixedSlots.add(
        WorkflowSlot.fromJson({...s.toJson(), 'id': 'diffusion_model'}),
      );
      continue;
    }
    fixedSlots.add(s);
  }
  final plan = WorkflowTemplate.fromJson({
    ...t.toManifestJson(),
    'requires_input_image': false,
    'slots': fixedSlots.map((s) => s.toJson()).toList(),
  }, branch);
  if (astra) _astraProjected[plan] = effectiveMode;
  if (desktop) _desktopPlans[plan] = true;
  return plan;
}

Object? controlSlotDefault(WorkflowTemplate t, WorkflowSlot s) {
  final v = t.workflowJson[s.nodeId]?['inputs']?[s.field];
  if (s.jsonMember case final member?) {
    if (v is! String || v.length > 8192) return null;
    try {
      final json = jsonDecode(v);
      return json is Map ? json[member] : null;
    } on FormatException {
      return null;
    }
  }
  return v is num || v is String ? v : s.defaultValue;
}

String? controlUnsupportedReason(WorkflowTemplate t, {String? mode}) =>
    controlWorkflowIssue(t, mode: mode)?.code;

ControlError? controlWorkflowIssue(WorkflowTemplate t, {String? mode}) {
  if (isControlBuiltin(t) && mode == null) return null;
  try {
    t = controlExecutableTemplate(t, mode: mode);
    final graph = t.workflowJson;
    final slots = t.parameterSlots;
    final ids = slots.map((s) => s.id).toSet();
    final references = ComfyUITextToImage.referenceSlots(t, graph);
    if (!ids.containsAll({
          'positive',
          'seed',
          'steps',
          if (references.isEmpty) ...['width', 'height'],
        }) ||
        ids.length != slots.length ||
        !_slotFields.keys.toSet().containsAll(ids)) {
      return const ControlError('unsupported_slots');
    }
    if (ids.intersection({
          'diffusion_model',
          'text_encoder',
          'vae',
        }).isNotEmpty &&
        !ids.containsAll({'diffusion_model', 'text_encoder', 'vae'})) {
      return const ControlError('unsupported_model_slots');
    }
    if (!{
      'SaveImage',
      'PreviewImage',
      'SaveImageWebsocket',
    }.contains(graph[t.outputSlots.single.nodeId]['class_type'])) {
      return const ControlError('unsupported_output');
    }
    for (final entry in graph.entries) {
      final raw = entry.value;
      if (raw is! Map || raw['inputs'] is! Map) {
        return ControlError('unsupported_node_type', node: entry.key);
      }
      if (!_pureTypes.contains(raw['class_type']) &&
          _adaptationApproved[t]?.nodeTypes[entry.key] != raw['class_type']) {
        if (_astraProjected[t] == null ||
            !_astraProfileTypes.contains(raw['class_type'])) {
          return ControlError('unsupported_node_type', node: entry.key);
        }
        _validateAstraNode(entry.key, raw);
      }
      final inputs = raw['inputs'] as Map;
      if (inputs.containsKey('batch_size') && inputs['batch_size'] != 1)
        return const ControlError('unsupported_batch');
      if (raw['class_type'] == 'LatentUpscaleBy') {
        final scale = inputs['scale_by'];
        if (scale is! num || !scale.isFinite || scale < 1 || scale > 2.0)
          return const ControlError('unsupported_upscale');
      }
    }
    for (final s in slots) {
      final n = graph[s.nodeId];
      final f = s.field;
      if (n is! Map ||
          f == null ||
          !((_slotFields[s.id]?.contains(f) ?? false) ||
              s.id == 'positive' &&
                  f == 'positive' &&
                  _adaptationApproved[t]?.nodeTypes[s.nodeId] ==
                      'WeiLinPromptUIWithoutLora') ||
          !(n['inputs'] as Map).containsKey(f) ||
          n['inputs'][f] is List ||
          n['inputs'][f] is Map)
        return const ControlError('unsupported_slot_binding');
      if (s.jsonMember != null &&
          !(n['class_type'] == 'ResolutionPreset' &&
              f == 'resolution_json' &&
              {'width', 'height'}.contains(s.id) &&
              s.jsonMember == s.id &&
              controlSlotDefault(t, s) is int)) {
        return const ControlError('unsupported_slot_binding');
      }
      if (f == 'value' &&
              s.id == 'steps' &&
              n['class_type'] != 'PrimitiveInt' ||
          f == 'value' && s.id == 'cfg' && n['class_type'] != 'PrimitiveFloat')
        return const ControlError('unsupported_slot_binding');
    }
    if (!graph.values.any(
      (n) => controlSamplerTypes.contains(n['class_type']),
    )) {
      return const ControlError('unsupported_sampler');
    }
  } on ControlError catch (e) {
    return e;
  } on Object {
    return const ControlError('invalid_graph');
  }
  return null;
}

String? controlCanonicalLora(String name, Iterable<String> allCatalog) {
  final key = comfyUIWorkflowLoraIdentity(name);
  if (key.isEmpty ||
      key.startsWith('/') ||
      key.split('/').any((x) => x == '..'))
    return null;
  final candidates = allCatalog
      .map((n) => (name: n, key: comfyUIWorkflowLoraIdentity(n)))
      .toList();
  final full = key.contains('/');
  // A bare LoraManager stem must not prefer the first file in a nested folder.
  final hits = candidates
      .where((n) => full ? n.key == key : n.key.split('/').last == key)
      .toSet();
  return hits.length == 1 ? hits.single.name : null;
}

List<ComfyUIWorkflowLoraEdit> controlEmbeddedLoraEdits(
  WorkflowTemplate t,
  String mode,
  List<ComfyUIWorkflowLoraEdit> inherited,
) {
  if (mode == 'append') return inherited;
  for (final raw in t.workflowJson.values) {
    final n = raw as Map;
    if ({'LoraLoader', 'LoraLoaderModelOnly'}.contains(n['class_type']) &&
        (n['inputs']['lora_name'] is! String ||
            extractComfyUINodeLoras(n).isNotEmpty)) {
      throw ControlError(
        'embedded_lora_not_editable',
        node: t.workflowJson.entries
            .firstWhere((e) => identical(e.value, raw))
            .key,
      );
    }
  }
  return [
    for (final group in comfyUIWorkflowLoraGroups(t.workflowJson))
      for (final entry in group.entries.where(
        (e) => mode == 'replace' || e.active,
      ))
        if (entry.locked)
          (throw ControlError(
            'embedded_lora_locked',
            node: group.node,
            index: entry.key.index,
          ))
        else
          ComfyUIWorkflowLoraEdit(
            templateId: t.id,
            version: t.version,
            key: entry.key,
            active: mode == 'disable_embedded' ? false : null,
            removed: mode == 'replace',
          ),
  ];
}

/// Reuse the precise same catalog representation as the native loader and
/// native LoRA addition paths. Unresolved values remain visible only to the
/// caller as a redacted validation error, never guessed by the agent.
({WorkflowTemplate template, List<ComfyUIWorkflowLoraEdit> edits})
controlNormalizeEmbedded(
  WorkflowTemplate t,
  Iterable<String> catalog,
  Iterable<ComfyUIWorkflowLoraEdit> inherited,
) {
  final graph = t.workflowJson;
  final names = <(String, int, String), String>{};
  for (final entry in graph.entries) {
    final n = entry.value as Map, i = n['inputs'] as Map;
    if ({'LoraLoader', 'LoraLoaderModelOnly'}.contains(n['class_type'])) {
      final name = i['lora_name'];
      if (name is String) {
        final resolved = controlCanonicalLora(name, catalog);
        if (resolved != null) i['lora_name'] = resolved;
      }
    }
    if (!{
      'Lora Loader (LoraManager)',
      'Lora Stacker (LoraManager)',
    }.contains(n['class_type']))
      continue;
    var rows = i['loras'];
    if (rows is Map) rows = rows['__value__'];
    if (rows is! List || comfyUIConnection(rows)) continue;
    for (final (index, row) in rows.indexed) {
      if (row is! Map || row['name'] is! String) continue;
      final name = row['name'] as String;
      final resolved = controlCanonicalLora(name, catalog);
      if (resolved == null) continue;
      final canonical = comfyUIWorkflowLoraIdentity(resolved);
      names[(entry.key, index, name)] = canonical;
      row['name'] = canonical;
    }
  }
  return (
    template: t,
    edits: [
      for (final e in inherited)
        ComfyUIWorkflowLoraEdit(
          templateId: e.templateId,
          version: e.version,
          key: (
            node: e.key.node,
            index: e.key.index,
            name: names[(e.key.node, e.key.index, e.key.name)] ?? e.key.name,
          ),
          model: e.model,
          clip: e.clip,
          active: e.active,
          removed: e.removed,
          linkWeights: e.linkWeights,
        ),
    ],
  );
}

bool controlFixedSeed(WorkflowTemplate t, {String? mode}) {
  if (isControlBuiltin(t)) return true;
  try {
    t = controlExecutableTemplate(t, mode: mode);
  } on Object {
    return false;
  }
  final seed = t.parameterSlots.where((s) => s.id == 'seed').firstOrNull;
  if (seed == null) return false;
  for (final n in comfyUIOrderedSamplerNodes(
    t.workflowJson,
    t.outputSlots.single.nodeId,
  )) {
    final f = n.inputs.containsKey('noise_seed') ? 'noise_seed' : 'seed';
    if (n.nodeId == seed.nodeId && seed.field == f) continue;
    final link = n.inputs[f];
    if (!comfyUIConnection(link) ||
        link[0] != seed.nodeId ||
        link[1] != 0 ||
        (!{
              'SeedNode',
              'PrimitiveInt',
            }.contains(t.workflowJson[seed.nodeId]['class_type']) &&
            _adaptationApproved[t]?.nodeTypes[seed.nodeId] !=
                'Seed (rgthree)')) {
      return false;
    }
  }
  return true;
}

Map<String, Set<String>> controlSamplerFields(
  WorkflowTemplate t, {
  String? mode,
}) {
  if (t.outputSlots.length != 1) return {};
  try {
    t = controlExecutableTemplate(t, mode: mode);
  } on Object {
    return {};
  }
  final out = <String, Set<String>>{};
  final builtin = isControlBuiltin(t);
  final slots = {for (final s in t.parameterSlots) (s.nodeId, s.field): s.id};
  try {
    for (final n in comfyUIOrderedSamplerNodes(
      t.workflowJson,
      t.outputSlots.single.nodeId,
    )) {
      if (_desktopPlans[t] != true &&
          !controlSamplerTypes.contains(
            t.workflowJson[n.nodeId]?['class_type'],
          )) {
        continue;
      }
      final fields = <String>{};
      for (final key in const [
        'steps',
        'cfg',
        'sampler_name',
        'sampler',
        'scheduler',
        'start_at_step',
        'end_at_step',
        'denoise',
      ]) {
        final v = n.inputs[key];
        final field = key == 'sampler_name' ? 'sampler' : key;
        if ((!builtin && v == null) ||
            v is Map ||
            v is List ||
            (builtin && slots[(n.nodeId, key)] != field)) {
          continue;
        }
        fields.add(field);
      }
      if (_desktopPlans[t] == true &&
          (n.inputs['noise_seed'] ?? n.inputs['seed']) is int) {
        fields.add('seed');
      }
      if (fields.isNotEmpty) out[n.nodeId] = fields;
    }
  } on Object {
    return {};
  }
  return out;
}

Map<String, Map<String, Object?>> controlOverrides(
  WorkflowTemplate t,
  Object? raw,
  Map<String, dynamic> args, {
  required bool Function(String node, String field) allowed,
  required List<String> samplers,
  required List<String> schedulers,
}) {
  if (raw == null) return {};
  requireControl(raw is Map && raw.length <= 16, 'invalid_sampler_overrides');
  final fields = controlSamplerFields(t);
  final result = <String, Map<String, Object?>>{};
  for (final e in (raw as Map).entries) {
    final id = e.key;
    requireControl(
      id is String &&
          fields.containsKey(id) &&
          e.value is Map &&
          (e.value as Map).isNotEmpty &&
          (e.value as Map).length <= 8,
      'invalid_sampler_node',
    );
    final node = id as String;
    final values = <String, Object?>{};
    for (final p in (e.value as Map).entries) {
      final f = p.key, v = p.value;
      requireControl(
        f is String && fields[node]!.contains(f) && allowed(node, f),
        'sampler_field_not_authorized',
      );
      final valid = switch (f) {
        'seed' => v is int && v >= 0 && v <= 9007199254740991,
        'steps' => v is int && v >= 1 && v <= 80,
        'start_at_step' || 'end_at_step' => v is int && v >= 0 && v <= 10000,
        'cfg' => v is num && v.isFinite && v >= 0 && v <= 30,
        'denoise' => v is num && v.isFinite && v >= 0 && v <= 1,
        'sampler' => v is String && samplers.contains(v),
        'scheduler' => v is String && schedulers.contains(v),
        _ => false,
      };
      requireControl(valid, 'invalid_sampler_value');
      for (final s in t.parameterSlots) {
        final matching =
            s.nodeId == node &&
            (s.field == f ||
                s.field == 'noise_seed' && f == 'seed' ||
                s.field == 'sampler_name' && f == 'sampler');
        if (matching && args.containsKey(s.id)) {
          requireControl(args[s.id] == v, 'conflicting_sampler_values');
        }
      }
      values[f as String] = v;
    }
    result[node] = values;
  }
  return result;
}

/// Validate effective graph after combining the template, top-level arguments
/// and per-node overrides. Preserve Comfy's existing 10000 "until end" sentinel.
void validateControlWindows(
  WorkflowTemplate t,
  Map<String, dynamic> graph, {
  int width = 1024,
  int height = 1024,
}) {
  if (isControlBuiltin(t)) return;
  for (final e
      in (_adaptationApproved[t]?.nodeTypes ?? const <String, String>{})
          .entries) {
    if (e.value != 'Seed (rgthree)') continue;
    final seed = graph[e.key]?['inputs']?['seed'];
    requireControl(
      seed is int && seed >= 0 && seed <= 1125899906842624,
      'invalid_deterministic_seed',
    );
  }
  double scale = 1;
  for (final node in graph.values.where(
    (n) => n['class_type'] == 'LatentUpscaleBy',
  )) {
    scale *= (node['inputs']['scale_by'] as num).toDouble();
  }
  requireControl(
    width * height * scale * scale <= 16 * 1024 * 1024,
    'invalid_upscale_budget',
  );
  Object? fixedValue(Object? v) {
    if (comfyUIConnection(v)) {
      final link = v as List, source = graph[link[0]];
      if (link[1] == 0 &&
          {'PrimitiveInt', 'PrimitiveFloat'}.contains(source?['class_type'])) {
        return source['inputs']['value'];
      }
    }
    return v;
  }

  for (final e in graph.entries) {
    final n = e.value;
    if (n is! Map || !controlSamplerTypes.contains(n['class_type'])) continue;
    final i = n['inputs'] as Map;
    final steps = fixedValue(i['steps']);
    requireControl(
      steps is int && steps >= 1 && steps <= 80,
      'invalid_steps_${e.key}',
    );
    if (n['class_type'] == 'KSamplerAdvanced') {
      final start = fixedValue(i['start_at_step']),
          end = fixedValue(i['end_at_step']);
      requireControl(
        start is int &&
            end is int &&
            start >= 0 &&
            start < (steps as int) &&
            end > start &&
            (end <= steps ||
                end == 10000 ||
                _desktopPlans[t] == true && end <= 10000),
        'invalid_step_window_${e.key}',
      );
    }
  }
}
