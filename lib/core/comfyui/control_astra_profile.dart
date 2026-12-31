part of 'control_workflows.dart';

const _astraId = 'workflow-7e67e05b-dd78-4f35-9531-669c67b622c0';
const _astraGraphDigest =
    '560e6a657dd2c47c5750b44f788e51820a5d4e6646b09934dd1b255a855568b6';
const controlGptAstraImageSlot = 'reference:1576:1573';
const _astraImageNode = '1576:1573';
const _astraProfileTypes = {
  'PromptSelector',
  'TriggerWord Toggle (LoraManager)',
  'SkipLayerGuidanceDiTSimple',
  'VAEDecodeTiled',
};
const controlGptAstraProjectionNotices = <String>[
  'uses_projected_render_only',
  'skips_interactive_picker',
  'skips_notifications_and_shared_vram_debug',
  'skips_conditional_save_and_local_preview_fallback',
];
final _astraProjected = Expando<String>();

/// Recognition alone does not authorize an edited graph with the same ID.
bool controlGptAstraProfile(WorkflowTemplate t) => t.id == _astraId;

const _astraBindings = <String, (String, String, String?)>{
  'positive': ('168', 'value', null),
  'negative': ('250', 'value', null),
  'seed': ('691:1240', 'seed', null),
  'width': ('76', 'resolution_json', 'width'),
  'height': ('76', 'resolution_json', 'height'),
  'steps': ('691:1240', 'steps', null),
  'cfg': ('691:1240', 'cfg', null),
  'sampler': ('691:1240', 'sampler_name', null),
  'scheduler': ('691:1240', 'scheduler', null),
  'diffusion_model': ('167:56', 'unet_name', null),
  'text_encoder': ('167:57', 'clip_name', null),
  'vae': ('167:58', 'vae_name', null),
  'image_review': ('691:688', 'switch', null),
};

WorkflowTemplate _astraProject(WorkflowTemplate original, String mode) {
  requireControl(
    const {'text', 'image'}.contains(mode),
    'unsupported_workflow_mode',
  );
  if (original.version != '1' ||
      WorkbenchControl.fingerprintJson(original.workflowJson) !=
          _astraGraphDigest) {
    throw const ControlError('astra_profile_changed');
  }
  final params = original.parameterSlots;
  if (params.length != _astraBindings.length ||
      params.map((s) => s.id).toSet().length != params.length ||
      params.any(
        (s) => _astraBindings[s.id] != (s.nodeId, s.field, s.jsonMember),
      ) ||
      original.outputSlots.length != 1 ||
      original.outputSlots.single.nodeId != '853' ||
      original.outputSlots.single.outputMethod != OutputMethod.httpHistory ||
      original.inputSlots.length != 1 ||
      original.inputSlots.single.nodeId != '1341:1340' ||
      original.inputSlots.single.field != 'image') {
    throw const ControlError('astra_profile_manifest_changed');
  }
  final graph =
      jsonDecode(jsonEncode(original.workflowJson)) as Map<String, dynamic>;
  Map<String, dynamic> input(String id) =>
      graph[id]['inputs'] as Map<String, dynamic>;

  // Use the original render output, not the UI review/save/fallback chain.
  // This intentionally changes only the transient external execution graph.
  input('853')['images'] = ['691:239', 0];
  input('691:1577')['switch'] = mode == 'image';
  input('691:53')['batch_size'] = 1; // the audited #207 literal is exactly one

  // These exact nodes are identity operations for their installed inputs and
  // outputs. Substitute only their audited producer links, in the private copy.
  const passThrough = {
    '299:316': 'any_01', // VAE-only rgthree switch
    '299:296': 'model',
    '276:265': 'any_03', // nonempty external prompt, sole rgthree input
    '276:416': 'source',
    '276:421': 'source',
    '279': 'source', // three PreviewAny String branches, no UI/log updates
  };
  for (final e in passThrough.entries) {
    final src = input(e.key)[e.value];
    if (!comfyUIConnection(src))
      throw ControlError('astra_profile_changed', node: e.key);
    for (final node in graph.values) {
      final fields = node['inputs'] as Map;
      for (final key in fields.keys.toList()) {
        final cur = fields[key];
        if (comfyUIConnection(cur) && cur[0] == e.key) {
          if (cur[1] != 0)
            throw ControlError('astra_profile_changed', node: e.key);
          fields[key] = src;
        }
      }
    }
    graph.remove(e.key);
  }

  final nativeSlots = [
    for (final s in original.slots)
      if (s.direction != SlotDirection.input && s.id != 'image_review') s,
    if (mode == 'image')
      const WorkflowSlot(
        id: controlGptAstraImageSlot,
        direction: SlotDirection.input,
        dataType: SlotDataType.image,
        nodeId: _astraImageNode,
        field: 'image',
        label: 'Reference image',
        required: true,
      ),
  ];
  return WorkflowTemplate.fromJson({
    ...original.toManifestJson(),
    'requires_input_image': false,
    'slots': nativeSlots.map((s) => s.toJson()).toList(),
  }, graph);
}

/// Guard success-only pure paths. In particular PromptSelector's error path
/// can consult its local database when a payload omits its selected text.
void _validateAstraNode(String id, Map node) {
  final inputs = node['inputs'] as Map;
  final valid = switch (node['class_type']) {
    'VAEDecodeTiled' =>
      inputs['tile_size'] == 512 &&
          inputs['overlap'] == 64 &&
          inputs['temporal_size'] == 64 &&
          inputs['temporal_overlap'] == 8,
    'SkipLayerGuidanceDiTSimple' =>
      const ['double_layers', 'single_layers'].every((key) {
            final v = inputs[key];
            return v is String &&
                v.length <= 256 &&
                RegExp(r'^[0-9, ]*$').hasMatch(v);
          }) &&
          inputs['start_percent'] == 0 &&
          inputs['end_percent'] == 1,
    'PromptSelector' => _astraValidSelector(inputs['selection_payload_json']),
    // Installed node only transforms bounded text from the audited LoRA
    // loader/payload, with no file or network APIs.
    'TriggerWord Toggle (LoraManager)' => jsonEncode(inputs).length <= 65536,
    _ => false,
  };
  if (!valid) throw ControlError('astra_profile_unsafe_node', node: id);
}

bool _astraValidSelector(Object? raw) {
  if (raw is! String || raw.length > 65536) return false;
  try {
    final p = jsonDecode(raw.isEmpty ? '{}' : raw);
    if (p is! Map ||
        (p['version'] ?? 1) != 1 ||
        (p['separator'] ?? ', ') is! String)
      return false;
    final rows = p['selections'] ?? const [];
    if (rows is! List || rows.length > 100) return false;
    final ids = <String>{};
    return rows.every((e) {
      if (e is! Map ||
          e['entryId'] is! String ||
          (e['entryId'] as String).isEmpty ||
          !ids.add(e['entryId'] as String) ||
          e['text'] is! String)
        return false;
      final w = e['weight'] ?? 1;
      return RegExp(r'^\d{1,2}(?:\.\d{1,2})?$').hasMatch(w.toString()) &&
          double.parse(w.toString()) <= 20;
    });
  } on Object {
    return false;
  }
}
