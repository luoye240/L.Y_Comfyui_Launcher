import 'dart:convert';

import 'comfyui_generation_record.dart';
import 'comfyui_lora_fingerprint.dart';
import 'comfyui_text_to_image.dart';
import 'comfyui_workflow_import.dart';
import 'comfyui_workflow_loras.dart';

typedef ComparisonPatch = void Function(Map<String, dynamic> json);

enum ComparisonValue {
  unknown,
  absent,
  enabled,
  disabled,
  snapshotA,
  snapshotB,
}

/// The test operation always starts from A's serialized values. No editor
/// controller, seed randomizer or current workflow participates in the copy.
class ComparisonRow {
  ComparisonRow(
    this.field,
    this.a,
    this.b, {
    this.detail = '',
    this.patch,
    this.alias = false,
  });
  final String field;
  final String detail;
  final Object? a;
  final Object? b;
  final bool alias;
  final ComparisonPatch? patch;
  bool get unknown =>
      a == ComparisonValue.unknown || b == ComparisonValue.unknown;
  bool get changed => a != b || unknown;
  bool get testable => changed && !unknown && patch != null;
}

class ComparisonRun {
  const ComparisonRun(this.selected, {this.first, this.second});
  final ComfyUIGenerationRecord selected;
  final ComfyUIGenerationRecord? first, second;

  factory ComparisonRun.resolve(
    ComfyUIGenerationRecord selected,
    Iterable<ComfyUIGenerationRecord> records,
  ) {
    records = records.where(
      (r) =>
          r.status == ComfyUIGenerationStatus.completed &&
          r.serverUrl == selected.serverUrl,
    );
    if (selected.firstPassTaskId case final parent?) {
      final first = records.where((r) => r.taskId == parent).firstOrNull;
      return ComparisonRun(selected, first: first, second: selected);
    }
    // Several experiments can reuse the same input. Do not guess the child.
    final children = records
        .where((r) => r.firstPassTaskId == selected.taskId)
        .map((r) => MapEntry(r.taskId, r));
    final second = Map.fromEntries(children).values.singleOrNull;
    return ComparisonRun(selected, first: selected, second: second);
  }

  ComfyUIGenerationRecord? at(int pass) => switch (pass) {
    1 => first,
    2 => second,
    _ => selected,
  };
}

class WorkbenchComparison {
  List<_LoraSlot> get _editable {
    final slots = _collect(a.parameters);
    if (partial) return [];
    return slots
        .where(
          (s) =>
              s.lora.active && s.kind != 'fixed' && s.original?.locked != true,
        )
        .toList();
  }

  List<({ComfyUILora lora, String label, bool modelOnly})> get labSlots => [
    for (final s in _editable)
      (
        lora: s.lora,
        label: '${s.lora.name} · ${s.kind} #${s.node ?? "-"} / ${s.index + 1}',
        modelOnly: s.modelOnly,
      ),
  ];

  List<({int slot, double? weight, ComfyUITextToImageParameters params})>
  labPlan({int? target, String weights = '', bool link = true}) {
    final slots = _editable;
    final base = a.parameters;
    final template = ComfyUITextToImage.templateFor(base);
    if (slots.isEmpty ||
        a.templateId != template.id ||
        a.templateVersion != template.version ||
        base.seed < 0) {
      throw StateError('Missing reproducible baseline');
    }
    final jobs = <(int, double?)>{};
    if (target == null) {
      for (var i = 0; i < slots.length; i++) {
        jobs.add((i, null));
      }
    } else {
      jobs.add((target, null));
      for (final value in weights.trim().split(RegExp(r'[,， ]+'))) {
        final d = double.parse(value);
        if (!d.isFinite || d.abs() > 2) throw FormatException(value);
        jobs.add((target, d));
      }
    }
    if (jobs.length > 12) throw const FormatException('Batch too large');
    final seen = {jsonEncode(ComfyUITextToImage.build(base))};
    final result =
        <({int slot, double? weight, ComfyUITextToImageParameters params})>[];
    for (final (i, d) in jobs) {
      final s = slots[i];
      final m = Map<String, dynamic>.of(base.toJson());
      final clip = link && !s.modelOnly ? d : s.lora.clipStrength;
      if (s.kind == 'added') {
        final list = [for (final item in base.loras) item.toJson()];
        if (d == null) {
          list[s.index]['active'] = false;
        } else {
          list[s.index]['model_strength'] = d;
          list[s.index]['clip_strength'] = clip!;
        }
        m['loras'] = list;
      } else {
        final wf = base.importedWorkflow!;
        final key = s.original!.key;
        m['workflow_lora_edits'] = [
          for (final e in base.workflowLoraEdits)
            if (e.key != key ||
                e.templateId != wf.id ||
                e.version != wf.version)
              e.toJson(),
          ComfyUIWorkflowLoraEdit(
            templateId: wf.id,
            version: wf.version,
            key: key,
            active: d != null,
            model: d ?? s.lora.modelStrength,
            clip: s.modelOnly ? null : clip ?? s.lora.clipStrength,
            linkWeights: false,
          ).toJson(),
        ];
      }
      final params = ComfyUITextToImageParameters.fromJson(m);
      if (seen.add(jsonEncode(ComfyUITextToImage.build(params)))) {
        result.add((slot: i, weight: d, params: params));
      } else if (d == null) {
        throw StateError('Indistinguishable bypass');
      }
    }
    return result;
  }

  WorkbenchComparison(this.a, this.b, this.fingerprints) {
    final left = a.parameters;
    final right = b.parameters;
    final ja = left.toJson();
    final jb = right.toJson();
    final ta = left.importedWorkflow;
    final tb = right.importedWorkflow;
    final sameGraph =
        a.templateId == b.templateId &&
        a.templateVersion == b.templateVersion &&
        jsonEncode(ja['workflow_snapshot']) ==
            jsonEncode(jb['workflow_snapshot']);
    _readLoras(left, right, sameGraph);
    String template(ComfyUIGenerationRecord r) =>
        '${r.parameters.importedWorkflow?.name ?? r.templateId} · ${r.templateVersion}';
    rows.add(ComparisonRow('workflow', template(a), template(b)));
    if (!sameGraph && template(a) == template(b)) {
      rows.add(
        ComparisonRow(
          'workflow',
          ComparisonValue.snapshotA,
          ComparisonValue.snapshotB,
        ),
      );
    }
    bool exposed(ComfyUITextToImageParameters p, String key) =>
        p.importedWorkflow?.parameterSlots.any((s) => s.id == key) ?? true;
    for (final key in [
      'checkpoint',
      'diffusion_model',
      'text_encoder',
      'vae',
      'positive',
      'negative',
      'seed',
      'width',
      'height',
      'steps',
      'cfg',
      'sampler',
      'scheduler',
      'image_review',
    ]) {
      final missingA = a.missingParameters.contains(key);
      final missingB = b.missingParameters.contains(key);
      if (!missingA && !missingB && ja[key] == null && jb[key] == null) {
        continue;
      }
      if (!exposed(left, key) &&
          !exposed(right, key) &&
          ta != null &&
          tb != null) {
        continue;
      }
      Object? read(
        ComfyUITextToImageParameters params,
        Map<String, dynamic> json,
        bool missing,
      ) => missing
          ? ComparisonValue.unknown
          : !exposed(params, key)
          ? ComparisonValue.absent
          : json[key];
      final av = read(left, ja, missingA);
      final bv = read(right, jb, missingB);
      rows.add(
        ComparisonRow(
          key,
          av,
          bv,
          patch:
              av == null ||
                  bv == null ||
                  !exposed(left, key) ||
                  !exposed(right, key)
              ? null
              : (map) => map[key] = bv,
        ),
      );
    }
    for (final key in ['roles', 'append_roles']) {
      if (ja[key] != null || jb[key] != null) {
        rows.add(
          ComparisonRow(
            key,
            ja[key] == null ? null : jsonEncode(ja[key]),
            jb[key] == null ? null : jsonEncode(jb[key]),
          ),
        );
      }
    }
    final refs = {...left.referenceImages.keys, ...right.referenceImages.keys};
    for (final id in refs) {
      rows.add(
        ComparisonRow(
          'input',
          left.referenceImages[id],
          right.referenceImages[id],
          detail: id,
        ),
      );
    }
    if (a.firstPassTaskId != null || b.firstPassTaskId != null) {
      rows.add(ComparisonRow('upstream', a.firstPassTaskId, b.firstPassTaskId));
    }
    _samplers(sameGraph);
    _fixedInputs();
  }

  final ComfyUIGenerationRecord a, b;
  final ComfyUILoraFingerprintIndex fingerprints;
  final rows = <ComparisonRow>[];
  bool _partial = false;
  bool get partial =>
      _partial ||
      a.missingParameters.isNotEmpty ||
      b.missingParameters.isNotEmpty ||
      a.source == ComfyUIGenerationSource.external ||
      b.source == ComfyUIGenerationSource.external;
  bool get differentInput => rows.any(
    (r) => r.changed && (r.field == 'upstream' || r.field == 'input'),
  );
  // Absent weights describe an addition/removal, not two further edits.
  int get changes => rows.where((r) {
    if (!r.changed || r.alias || r.unknown) return false;
    if ((r.field == 'model_strength' || r.field == 'clip_strength') &&
        (r.a == null || r.b == null)) {
      return false;
    }
    return true;
  }).length;

  // Check both before confirmation and again when a queued request starts.
  static bool canSubmitTo(ComfyUIGenerationRecord base, String? endpoint) =>
      base.status == ComfyUIGenerationStatus.completed &&
      base.serverUrl.isNotEmpty &&
      base.serverUrl == endpoint;

  ComfyUITextToImageParameters trial(ComparisonRow row) {
    if (partial || !rows.contains(row) || !row.testable) {
      throw StateError('Unavailable comparison');
    }
    final base = a.parameters;
    final template = ComfyUITextToImage.templateFor(base);
    if (template.id != a.templateId || template.version != a.templateVersion) {
      throw StateError('Missing template snapshot');
    }
    final map = Map<String, dynamic>.of(base.toJson());
    row.patch!(map);
    final candidate = ComfyUITextToImageParameters.fromJson(map);
    final before = ComfyUITextToImage.build(base);
    final after = ComfyUITextToImage.build(candidate);
    if (jsonEncode(before) == jsonEncode(after)) {
      throw StateError('Setting has no effect on graph');
    }
    return candidate;
  }

  void _samplers(bool sameGraph) {
    final left = a.parameters.samplerOverrides,
        right = b.parameters.samplerOverrides;
    for (final node in {...left.keys, ...right.keys}) {
      final x = left[node] ?? const <String, Object?>{},
          y = right[node] ?? const <String, Object?>{};
      for (final key in {...x.keys, ...y.keys}) {
        if (key == 'random_seed') continue;
        rows.add(
          ComparisonRow(
            key,
            x[key],
            y[key],
            detail: '#$node',
            patch: !sameGraph || x[key] == null || y[key] == null
                ? null
                : (m) {
                    m['sampler_overrides'] = {
                      ...left,
                      node: {...x, key: y[key]},
                    };
                  },
          ),
        );
      }
    }
  }

  // Some imported workflows expose no parameter for fixed settings.
  void _fixedInputs() {
    Map<String, Object> read(ComfyUITextToImageParameters params) {
      final out = <String, Object>{};
      final wf = params.importedWorkflow;
      if (wf == null) return out;
      for (final entry in wf.workflowJson.entries) {
        final node = entry.value;
        if (node is! Map || node['inputs'] is! Map) continue;
        final inputs = node['inputs'] as Map;
        for (final key in [
          'denoise',
          'vae_name',
          'ckpt_name',
          'unet_name',
          'clip_name',
          'steps',
          'cfg',
          'sampler_name',
          'scheduler',
          'seed',
          'noise_seed',
        ]) {
          final field =
              const {
                'vae_name': 'vae',
                'ckpt_name': 'checkpoint',
                'unet_name': 'diffusion_model',
                'clip_name': 'text_encoder',
                'sampler_name': 'sampler',
                'noise_seed': 'seed',
              }[key] ??
              key;
          final value = inputs[key];
          if (value is! num && value is! String) continue;
          if (wf.parameterSlots.any(
                (s) => s.nodeId == entry.key && s.id == field,
              ) ||
              params.samplerOverrides[entry.key]?[field] != null) {
            continue;
          }
          out['$field#${entry.key}'] = value as Object;
        }
      }
      return out;
    }

    final x = read(a.parameters), y = read(b.parameters);
    for (final id in {...x.keys, ...y.keys}) {
      rows.add(
        ComparisonRow(
          id.split('#').first,
          x[id],
          y[id],
          detail: id.substring(id.indexOf('#')),
        ),
      );
    }
  }

  void _readLoras(
    ComfyUITextToImageParameters left,
    ComfyUITextToImageParameters right,
    bool sameGraph,
  ) {
    if (a.missingParameters.contains('loras') ||
        b.missingParameters.contains('loras')) {
      Object side(ComfyUIGenerationRecord r) =>
          r.missingParameters.contains('loras')
          ? ComparisonValue.unknown
          : r.parameters.loras.map((l) => l.name).join(', ');
      rows.add(ComparisonRow('lora', side(a), side(b)));
      return;
    }
    final x = _collect(left), y = _collect(right);
    final used = <int>{};
    for (final item in x) {
      final matches = y.indexed.where(
        (e) => !used.contains(e.$1) && e.$2.identity == item.identity,
      );
      final match =
          matches
              .where((e) => e.$2.node == item.node && e.$2.kind == item.kind)
              .firstOrNull ??
          matches.firstOrNull;
      if (match != null) used.add(match.$1);
      _pair(item, match?.$2, sameGraph);
    }
    for (final (i, item) in y.indexed) {
      if (!used.contains(i)) _pair(null, item, sameGraph);
    }
  }

  List<_LoraSlot> _collect(ComfyUITextToImageParameters p) {
    final slots = <_LoraSlot>[];
    void add(
      ComfyUILora l,
      int index,
      String kind, {
      ComfyUIWorkflowLora? original,
      bool modelOnly = false,
    }) {
      slots.add(
        _LoraSlot(
          l,
          index,
          kind,
          original,
          modelOnly,
          fingerprints.canonicalKey(l.name, sha256: l.sha256),
        ),
      );
    }

    final wf = p.importedWorkflow;
    if (wf == null) {
      for (final (i, item) in p.loras.indexed) {
        add(item, i, 'added');
      }
      return slots;
    }
    try {
      final graph =
          jsonDecode(jsonEncode(wf.workflowJson)) as Map<String, dynamic>;
      final branch = comfyUIOutputBranch(
        graph,
        wf.outputSlots.single.nodeId,
        activeSwitchesOnly: true,
      );
      final targets = {
        for (final t in comfyUIWorkflowLoraTargets(branch)) t.node: t,
      };
      for (final (i, item) in p.loras.indexed) {
        // The graph builder skips unbound legacy entries.
        if (item.workflowNode == null) continue;
        final target = targets[item.workflowNode];
        if (target == null) _partial = true;
        add(item, i, 'added', modelOnly: target?.modelOnly ?? false);
      }
      final edits = {
        for (final e in p.workflowLoraEdits)
          if (e.templateId == wf.id && e.version == wf.version) e.key: e,
      };
      for (final group in comfyUIWorkflowLoraGroups(branch)) {
        for (final original in group.entries) {
          final edit = original.locked ? null : edits[original.key];
          if (edit?.removed == true) continue;
          final model = edit?.model ?? original.model;
          add(
            ComfyUILora(
              name: original.key.name,
              modelStrength: model,
              clipStrength: edit?.clip ?? original.clip ?? model,
              active: edit?.active ?? original.active,
              workflowNode: group.node,
            ),
            original.key.index,
            'manager',
            original: original,
            modelOnly: group.modelOnly,
          );
        }
      }
      for (final entry in branch.entries) {
        final node = entry.value as Map;
        if (!const {
          'LoraLoader',
          'LoraLoaderModelOnly',
          'Power Lora Loader (rgthree)',
        }.contains(node['class_type'])) {
          continue;
        }
        for (final (i, l) in extractComfyUINodeLoras(
          node,
          includeInactive: true,
        ).indexed) {
          add(
            ComfyUILora(
              name: l.name,
              modelStrength: l.modelStrength,
              clipStrength: l.clipStrength,
              active: l.active,
              workflowNode: entry.key,
            ),
            i,
            'fixed',
            modelOnly: node['class_type'] == 'LoraLoaderModelOnly',
          );
        }
      }
    } on Object {
      _partial = true;
      rows.add(
        ComparisonRow('lora', ComparisonValue.unknown, ComparisonValue.unknown),
      );
    }
    return slots;
  }

  void _pair(_LoraSlot? x, _LoraSlot? y, bool sameGraph) {
    final slot = x ?? y!;
    final label = slot.lora.name;
    final node = slot.node;
    final detail = node == null ? label : '$label · #$node';
    final canEdit =
        sameGraph &&
        slot.kind != 'fixed' &&
        slot.original?.locked != true &&
        (x == null || y == null || x.kind == y.kind && x.node == y.node);
    void apply(Map<String, dynamic> m, String field, Object? value) {
      if (slot.kind == 'added') {
        final list = [for (final l in a.parameters.loras) l.toJson()];
        if (y == null) {
          list.removeAt(slot.index);
        } else if (x == null) {
          list.insert(slot.index.clamp(0, list.length), slot.lora.toJson());
        } else {
          list[x.index][field] = value!;
        }
        m['loras'] = list;
      } else {
        final key = slot.original!.key;
        final edits = a.parameters.workflowLoraEdits;
        final wf = a.parameters.importedWorkflow!;
        bool matches(ComfyUIWorkflowLoraEdit e) =>
            e.key == key && e.templateId == wf.id && e.version == wf.version;
        final old = edits.where(matches).lastOrNull;
        final update = ComfyUIWorkflowLoraEdit(
          templateId: wf.id,
          version: wf.version,
          key: key,
          removed: y == null,
          active: x == null
              ? y?.lora.active
              : field == 'active'
              ? value as bool
              : old?.active,
          model: x == null
              ? y?.lora.modelStrength
              : field == 'model_strength'
              ? value as double
              : old?.model,
          clip: x == null
              ? y?.lora.clipStrength
              : field == 'clip_strength'
              ? value as double
              // A missing CLIP weight implicitly follows model strength.
              // Freeze the old effective value for a model-only experiment.
              : field == 'model_strength' && !slot.modelOnly
              ? x.lora.clipStrength
              : old?.clip,
          linkWeights: field == 'active' ? old?.linkWeights : false,
        );
        m['workflow_lora_edits'] = [
          for (final e in edits)
            if (!matches(e)) e.toJson(),
          update.toJson(),
        ];
      }
    }

    Object state(_LoraSlot? e) => e == null
        ? ComparisonValue.absent
        : e.lora.active
        ? ComparisonValue.enabled
        : ComparisonValue.disabled;
    rows.add(
      ComparisonRow(
        'lora',
        state(x),
        state(y),
        detail: detail,
        patch: canEdit && (x?.lora.active == true || y?.lora.active == true)
            ? (m) => apply(m, 'active', y?.lora.active)
            : null,
      ),
    );
    if (x != null && y != null) {
      if (x.lora.name != y.lora.name) {
        rows.add(
          ComparisonRow(
            'rename',
            x.lora.name,
            y.lora.name,
            detail: detail,
            alias: true,
          ),
        );
      }
      if (x.node != y.node || x.kind != y.kind || x.index != y.index) {
        String loc(_LoraSlot item) => '${item.node ?? '—'} · ${item.index + 1}';
        rows.add(ComparisonRow('node', loc(x), loc(y), detail: detail));
      }
    }
    void weight(String field, double? av, double? bv) {
      rows.add(
        ComparisonRow(
          field,
          av,
          bv,
          detail: detail,
          patch:
              canEdit &&
                  x?.lora.active == true &&
                  y?.lora.active == true &&
                  bv != null &&
                  av != null
              ? (m) => apply(m, field, bv)
              : null,
        ),
      );
    }

    weight('model_strength', x?.lora.modelStrength, y?.lora.modelStrength);
    if (x?.modelOnly == false || y?.modelOnly == false) {
      weight(
        'clip_strength',
        x?.modelOnly == true ? null : x?.lora.clipStrength,
        y?.modelOnly == true ? null : y?.lora.clipStrength,
      );
    }
  }
}

class _LoraSlot {
  const _LoraSlot(
    this.lora,
    this.index,
    this.kind,
    this.original,
    this.modelOnly,
    this.identity,
  );
  final ComfyUILora lora;
  final int index;
  final String kind, identity;
  final ComfyUIWorkflowLora? original;
  final bool modelOnly;
  String? get node => lora.workflowNode;
}
