part of 'control_workflows.dart';

const _adaptationRulebook = 'workbench-structural-v1';
typedef _AdaptationMark = ({String mode, Map<String, String> nodeTypes});
final _adaptationApproved = Expando<_AdaptationMark>(
  'approved local adaptation',
);

class ControlAdaptationDiagnostic {
  const ControlAdaptationDiagnostic(
    this.code, {
    this.node,
    this.nodeType,
    this.blocking = true,
  });
  final String code;
  final String? node, nodeType;
  final bool blocking;
}

/// A user-owned approval describes a locally derived plan, never a graph or a
/// server/API instruction. It cannot be supplied by an external agent.
class ControlAdaptationDeclaration {
  ControlAdaptationDeclaration({
    required this.workflowId,
    required this.workflowVersion,
    required this.mode,
    required this.graphDigest,
    required this.definitionsDigest,
    required this.planDigest,
    required Iterable<String> rules,
    required Iterable<String> nodeTypes,
  }) : rules = List.unmodifiable(rules.toSet().toList()..sort()),
       nodeTypes = List.unmodifiable(nodeTypes.toSet().toList()..sort());
  final String workflowId,
      workflowVersion,
      mode,
      graphDigest,
      definitionsDigest,
      planDigest;
  final List<String> rules, nodeTypes;
  String get signature => WorkbenchControl.fingerprintJson(_unsigned());
  Map<String, dynamic> _unsigned() => {
    'rulebook': _adaptationRulebook,
    'workflow_id': workflowId,
    'workflow_version': workflowVersion,
    'mode': mode,
    'graph_digest': graphDigest,
    'definitions_digest': definitionsDigest,
    'plan_digest': planDigest,
    'rules': rules,
    'node_types': nodeTypes,
  };
  Map<String, dynamic> toJson() => {..._unsigned(), 'signature': signature};
  factory ControlAdaptationDeclaration.fromJson(Map<String, dynamic> json) {
    try {
      final approval = ControlAdaptationDeclaration(
        workflowId: json['workflow_id'] as String,
        workflowVersion: json['workflow_version'] as String,
        mode: json['mode'] as String,
        graphDigest: json['graph_digest'] as String,
        definitionsDigest: json['definitions_digest'] as String,
        planDigest: json['plan_digest'] as String,
        rules: (json['rules'] as List).cast<String>(),
        nodeTypes: (json['node_types'] as List).cast<String>(),
      );
      if (json['rulebook'] != _adaptationRulebook ||
          json['signature'] != approval.signature ||
          !const {'text', 'image'}.contains(approval.mode) ||
          ![
            approval.graphDigest,
            approval.definitionsDigest,
            approval.planDigest,
          ].every(RegExp(r'^[a-f0-9]{64}$').hasMatch)) {
        throw const FormatException('Invalid local adaptation declaration');
      }
      return approval;
    } on Object {
      throw const FormatException('Invalid local adaptation declaration');
    }
  }
}

class ControlAdaptationReport {
  ControlAdaptationReport._({
    required this.state,
    required this.mode,
    required this.graphDigest,
    required this.definitionsDigest,
    required List<ControlAdaptationDiagnostic> diagnostics,
    required Map<String, dynamic> descriptor,
    this.declaration,
    this.candidate,
    _AdaptationMark? mark,
  }) : diagnostics = List.unmodifiable(diagnostics),
       _descriptor = Map.unmodifiable(descriptor),
       _mark = mark;
  final String state, mode, graphDigest, definitionsDigest;
  final List<ControlAdaptationDiagnostic> diagnostics;
  final ControlAdaptationDeclaration? declaration;

  /// Local-only review object; it carries no approval marker until compiled by
  /// the trusted dispatcher with an actual locally approved declaration.
  final WorkflowTemplate? candidate;
  final _AdaptationMark? _mark;
  final Map<String, dynamic> _descriptor;
  Map<String, dynamic> publicDescriptor() => Map.of(_descriptor);
}

const _adaptationEffects = {
  'easy cleanGpuUsed',
  'easy clearCacheAll',
  'VRAM_Debug',
  'SimpleNotify',
  'ConditionalSaveImage',
  'PromptExpand',
  'AaaliceImagePicker',
};

Map<String, dynamic> _adaptationBranch(WorkflowTemplate t, String mode) {
  if (controlGptAstraProfile(t))
    return controlExecutableTemplate(t, mode: mode).workflowJson;
  if (t.outputSlots.length != 1)
    throw const ControlError('input_or_output_not_supported');
  return comfyUIOutputBranch(
    t.workflowJson,
    t.outputSlots.single.nodeId,
    activeSwitchesOnly: true,
  );
}

Set<String> controlAdaptationTypes(WorkflowTemplate t, {String mode = 'text'}) {
  try {
    return _adaptationBranch(
      t,
      mode,
    ).values.map((n) => n['class_type']).whereType<String>().toSet();
  } on Object {
    return {};
  }
}

Map<String, dynamic> _adaptationDescriptor(
  Map<String, dynamic> graph,
  int outputCount,
) {
  final names = graph.values
      .map((n) => n['class_type'])
      .whereType<String>()
      .toList();
  final references = names
      .where((x) => x == 'LoadImage' || x.startsWith('VHS_Load'))
      .length;
  return {
    'nodeCount': names.length,
    'outputCount': outputCount,
    'samplerCount': names.where(controlSamplerTypes.contains).length,
    'referenceCount': references,
    'hasBranchSwitch': names.any(
      (x) => x.contains('Switch') || x == 'ImpactIfNone',
    ),
    'hasInteractiveReview': names.contains('AaaliceImagePicker'),
    'hasLocalFiles': references > 0,
    'hasOtherEffects': names.any(_adaptationEffects.contains),
    'hasUnrecognizedNodes': names.any((x) => !_pureTypes.contains(x)),
  };
}

ControlAdaptationReport inspectControlAdaptation(
  WorkflowTemplate t,
  Map<String, dynamic> definitions, {
  String mode = 'text',
}) {
  final graphDigest = controlWorkflowDigest(t);
  var descriptor = _adaptationDescriptor({}, t.outputSlots.length);
  var definitionsDigest = WorkbenchControl.fingerprintJson(const {});
  final diagnostics = <ControlAdaptationDiagnostic>[];
  ControlAdaptationReport blocked(String code, {String? node, String? type}) {
    diagnostics.add(
      ControlAdaptationDiagnostic(code, node: node, nodeType: type),
    );
    return ControlAdaptationReport._(
      state: 'blocked',
      mode: mode,
      graphDigest: graphDigest,
      definitionsDigest: definitionsDigest,
      diagnostics: diagnostics,
      descriptor: descriptor,
    );
  }

  if (!const {'text', 'image'}.contains(mode))
    return blocked('unsupported_workflow_mode');
  try {
    final active = _adaptationBranch(t, mode);
    descriptor = _adaptationDescriptor(active, t.outputSlots.length);
    final types =
        active.values.map((n) => n['class_type'] as String).toSet().toList()
          ..sort();
    final relevant = <String, dynamic>{};
    for (final type in types) {
      if (definitions[type] case final Map info) relevant[type] = info;
    }
    definitionsDigest = WorkbenchControl.fingerprintJson(relevant);
    final sourceIssue = controlWorkflowIssue(
      t,
      mode: controlGptAstraProfile(t) ? mode : null,
    );
    final needsRef = (descriptor['referenceCount'] as int) > 0;
    if (mode == 'text' && needsRef || mode == 'image' && !needsRef) {
      return blocked(
        mode == 'text'
            ? 'active_reference_requires_image_mode'
            : 'no_active_reference_for_image_mode',
      );
    }
    if (sourceIssue == null) {
      return ControlAdaptationReport._(
        state: 'verified_base',
        mode: mode,
        graphDigest: graphDigest,
        definitionsDigest: definitionsDigest,
        diagnostics: diagnostics,
        descriptor: descriptor,
      );
    }
    if (controlGptAstraProfile(t))
      return blocked(sourceIssue.code, node: sourceIssue.node);
    if (active.length > 256) return blocked('unsupported_graph');
    final graph = jsonDecode(jsonEncode(active)) as Map<String, dynamic>;
    final permitted = <String, String>{};
    final applied = <String>{};
    for (final e in graph.entries) {
      final n = e.value as Map;
      final type = n['class_type'] as String;
      if (_pureTypes.contains(type)) continue;
      if (_adaptationEffects.contains(type)) {
        diagnostics.add(
          ControlAdaptationDiagnostic(
            'adaptation_side_effect_blocked',
            node: e.key,
            nodeType: type,
          ),
        );
        continue;
      }
      final def = relevant[type];
      final inputs = n['inputs'] as Map;
      String? rule;
      if (def is Map) {
        switch (type) {
          case 'Seed (rgthree)':
            if (_adaptationDefinition(def, 'rgthree-comfy', ['INT']) &&
                _adaptationHasField(def, 'seed', 'INT') &&
                inputs.keys.every((k) => k == 'seed') &&
                inputs['seed'] is int &&
                t.parameterSlots.any(
                  (s) =>
                      s.id == 'seed' && s.nodeId == e.key && s.field == 'seed',
                )) {
              final domain = def['input']?['required']?['seed'];
              if (domain is List &&
                  domain.length > 1 &&
                  domain[1] is Map &&
                  domain[1]['max'] is num &&
                  (domain[1]['max'] as num) > 0) {
                inputs['seed'] = 0; // never execute rgthree's random sentinels
                rule = 'rgthree_seed_requires_nonnegative_request_seed';
              }
            }
            break;
          case 'SkipLayerGuidanceDiTSimple':
            if (_adaptationDefinition(def, 'comfy_extras.nodes_slg', [
                  'MODEL',
                ]) &&
                _adaptationHasField(def, 'model', 'MODEL') &&
                _adaptationValidSlg(inputs)) {
              rule = 'slg_bounded_literal_layers';
            }
            break;
          case 'WeiLinPromptUIWithoutLora':
            if (_adaptationDefinition(def, 'weilin-comfyui-tools', [
                  'STRING',
                  'CONDITIONING',
                  'CLIP',
                ]) &&
                _adaptationHasField(def, 'positive', 'STRING') &&
                _adaptationHasField(def, 'auto_random', 'BOOLEAN') &&
                inputs['positive'] is String &&
                (inputs['positive'] as String).length <= 32768 &&
                inputs['auto_random'] is bool &&
                inputs.keys.every(
                  const {
                    'positive',
                    'auto_random',
                    'random_template',
                    'temp_str',
                    'opt_text',
                    'opt_clip',
                    '����ʾ�ʱ༭��',
                  }.contains,
                )) {
              inputs['auto_random'] = false;
              inputs.remove('random_template');
              inputs.remove('temp_str');
              inputs.remove('����ʾ�ʱ༭��');
              rule = 'weilin_static_prompt_only';
            }
            break;
          case 'TriggerWord Toggle (LoraManager)':
            if (_adaptationDefinition(def, 'comfyui-lora-manager', [
                  'STRING',
                ]) &&
                _adaptationHasField(def, 'group_mode', 'BOOLEAN') &&
                _adaptationHasField(def, 'default_active', 'BOOLEAN') &&
                inputs.keys.every(
                  const {
                    'group_mode',
                    'default_active',
                    'allow_strength_adjustment',
                    'toggle_trigger_words',
                    'orinalMessage',
                    'trigger_words',
                  }.contains,
                ) &&
                jsonEncode(inputs).length <= 65536) {
              rule = 'lora_trigger_toggle_bounded_text';
            }
            break;
        }
      }
      if (rule == null) {
        diagnostics.add(
          ControlAdaptationDiagnostic(
            def == null
                ? 'adaptation_definition_missing'
                : 'adaptation_no_reviewed_rule',
            node: e.key,
            nodeType: type,
          ),
        );
      } else {
        permitted[e.key] = type;
        applied.add(rule);
        diagnostics.add(
          ControlAdaptationDiagnostic(
            rule,
            node: e.key,
            nodeType: type,
            blocking: false,
          ),
        );
      }
    }
    if (diagnostics.any((x) => x.blocking)) {
      return ControlAdaptationReport._(
        state: 'blocked',
        mode: mode,
        graphDigest: graphDigest,
        definitionsDigest: definitionsDigest,
        diagnostics: diagnostics,
        descriptor: descriptor,
      );
    }
    if (applied.isEmpty)
      return blocked(sourceIssue.code, node: sourceIssue.node);
    final slots = <WorkflowSlot>[];
    for (final s in t.slots) {
      if (!graph.containsKey(s.nodeId)) continue;
      if (s.id == 'seed' && permitted[s.nodeId] == 'Seed (rgthree)') {
        final cap =
            (relevant[permitted[s
                        .nodeId]]['input']['required']['seed'][1]['max']
                    as num)
                .toDouble();
        slots.add(
          WorkflowSlot.fromJson({
            ...s.toJson(),
            'min': 0,
            'max': cap < 1125899906842624 ? cap : 1125899906842624.0,
            'default': 0,
          }),
        );
      } else {
        slots.add(s);
      }
    }
    final intermediate = WorkflowTemplate.fromJson({
      ...t.toManifestJson(),
      'slots': slots.map((s) => s.toJson()).toList(),
    }, graph);
    final candidate = controlExecutableTemplate(intermediate);
    final mark = (
      mode: mode,
      nodeTypes: Map<String, String>.unmodifiable(permitted),
    );
    _adaptationApproved[candidate] =
        mark; // scoped use solely for local validation
    final issue = controlWorkflowIssue(candidate, mode: mode);
    _adaptationApproved[candidate] = null;
    if (issue != null)
      return blocked(
        issue.code,
        node: issue.node,
        type: candidate.workflowJson[issue.node]?['class_type'] as String?,
      );
    final missing = candidate.workflowJson.entries
        .where((e) => relevant[e.value['class_type']] is! Map)
        .firstOrNull;
    if (missing != null)
      return blocked(
        'adaptation_definition_missing',
        node: missing.key,
        type: missing.value['class_type'] as String?,
      );
    try {
      validateImportedWorkflow(
        candidate.workflowJson,
        relevant,
        output: candidate.outputSlots.single.nodeId,
        allowUnselectedReferences: true,
      );
    } on Object {
      return blocked('adaptation_native_validation_failed');
    }
    final declarations = ControlAdaptationDeclaration(
      workflowId: t.id,
      workflowVersion: t.version,
      mode: mode,
      graphDigest: graphDigest,
      definitionsDigest: definitionsDigest,
      planDigest: controlWorkflowDigest(candidate),
      rules: applied,
      nodeTypes: types,
    );
    return ControlAdaptationReport._(
      state: 'review_required',
      mode: mode,
      graphDigest: graphDigest,
      definitionsDigest: definitionsDigest,
      diagnostics: diagnostics,
      descriptor: descriptor,
      declaration: declarations,
      candidate: candidate,
      mark: mark,
    );
  } on ControlError catch (e) {
    return blocked(e.code, node: e.node);
  } on Object {
    return blocked('invalid_graph');
  }
}

WorkflowTemplate compileControlAdaptation(
  WorkflowTemplate t,
  Map<String, dynamic> definitions,
  ControlAdaptationDeclaration approval,
) {
  final report = inspectControlAdaptation(t, definitions, mode: approval.mode);
  final derived = report.declaration;
  if (derived == null ||
      derived.signature != approval.signature ||
      report._mark == null) {
    throw const ControlError('control_adaptation_review_required');
  }
  final plan = report.candidate!;
  _adaptationApproved[plan] = report._mark;
  return plan;
}

bool _adaptationDefinition(Map def, String module, List<String> output) {
  final declared = def['python_module'];
  return declared is String &&
      (declared.toLowerCase() == module ||
          declared.toLowerCase().endsWith('.$module')) &&
      def['output'] is List &&
      jsonEncode(def['output']) == jsonEncode(output);
}

bool _adaptationHasField(Map def, String name, String kind) {
  final x =
      def['input']?['required']?[name] ?? def['input']?['optional']?[name];
  return x is List && x.isNotEmpty && x.first == kind;
}

bool _adaptationValidSlg(Map inputs) {
  if (!inputs.keys.every(
    const {
      'model',
      'double_layers',
      'single_layers',
      'start_percent',
      'end_percent',
    }.contains,
  ))
    return false;
  if (!comfyUIConnection(inputs['model'])) return false;
  final first = inputs['start_percent'], last = inputs['end_percent'];
  if (first is! num ||
      last is! num ||
      !first.isFinite ||
      !last.isFinite ||
      first < 0 ||
      last > 1 ||
      first > last)
    return false;
  for (final name in const ['double_layers', 'single_layers']) {
    final raw = inputs[name] ?? '';
    if (raw is! String ||
        raw.length > 256 ||
        !RegExp(r'^[0-9, ]*$').hasMatch(raw))
      return false;
    final matches = RegExp(r'\d+').allMatches(raw).toList();
    if (matches.length > 48 ||
        matches.any((m) => (int.tryParse(m.group(0)!) ?? 999) > 127))
      return false;
  }
  return true;
}
