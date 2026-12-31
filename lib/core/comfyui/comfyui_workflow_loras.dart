import 'package:path/path.dart' as p;

import 'comfyui_lora_previews.dart';
import 'comfyui_text_to_image.dart';
import 'workflow_template.dart';

const _loader = 'Lora Loader (LoraManager)';
const _stacker = 'Lora Stacker (LoraManager)';
const _nativeTargets = {
  'KSampler',
  'KSamplerAdvanced',
  'SamplerCustom',
  'BasicGuider',
  'CFGGuider',
  'DualCFGGuider',
};

typedef ComfyUIWorkflowLoraKey = ({String node, int index, String name});

class ComfyUIWorkflowLoraEdit {
  const ComfyUIWorkflowLoraEdit({
    required this.templateId,
    required this.version,
    required this.key,
    this.model,
    this.clip,
    this.active,
    this.removed = false,
    this.linkWeights,
  });

  final String templateId, version;
  final ComfyUIWorkflowLoraKey key;
  final double? model, clip;
  final bool? active;
  final bool removed;
  final bool? linkWeights;

  bool get isEmpty =>
      model == null &&
      clip == null &&
      active == null &&
      !removed &&
      linkWeights == null;

  Map<String, Object> toJson() => {
    'template': templateId,
    'version': version,
    'node': key.node,
    'index': key.index,
    'name': key.name,
    if (model case final weight?) 'model': weight,
    if (clip case final weight?) 'clip': weight,
    if (active case final enabled?) 'active': enabled,
    if (removed) 'removed': true,
    if (linkWeights case final linked?) 'link_weights': linked,
  };

  static Iterable<ComfyUIWorkflowLoraEdit> readList(Object? json) sync* {
    if (json is! List) return;
    for (final entry in json.whereType<Map>()) {
      if (entry case {
        'template': final String template,
        'version': final String version,
        'node': final String node,
        'index': final int index,
        'name': final String name,
      }) {
        yield ComfyUIWorkflowLoraEdit(
          templateId: template,
          version: version,
          key: (node: node, index: index, name: name),
          model: _weight(entry['model']),
          clip: _weight(entry['clip']),
          active: entry['active'] is bool ? entry['active'] as bool : null,
          removed: entry['removed'] == true,
          linkWeights: entry['link_weights'] is bool
              ? entry['link_weights'] as bool
              : null,
        );
      }
    }
  }
}

class ComfyUIWorkflowLora {
  const ComfyUIWorkflowLora({
    required this.key,
    required this.model,
    required this.clip,
    required this.active,
    required this.locked,
  });

  final ComfyUIWorkflowLoraKey key;
  final double model;
  final double? clip;
  final bool active, locked;
}

typedef ComfyUIWorkflowLoraGroup = ({
  String node,
  String type,
  String? source,
  bool modelOnly,
  List<ComfyUIWorkflowLora> entries,
});

typedef ComfyUIWorkflowLoraTarget = ({
  String node,
  String type,
  bool modelOnly,
  bool manager,
});

typedef ComfyUIWorkflowLoraAddition = ({
  String? node,
  String name,
  double model,
  double clip,
});

String comfyUIWorkflowLoraIdentity(String name) =>
    comfyUILoraPath(name).replaceFirst(
      RegExp(r'\.(safetensors|ckpt|pt|pth|bin)$', caseSensitive: false),
      '',
    );

List<ComfyUIWorkflowLoraTarget> comfyUIWorkflowLoraTargets(
  Map<String, dynamic> branch,
) {
  final manager = [
    for (final group in comfyUIWorkflowLoraGroups(branch))
      if (branch[group.node]['inputs']['loras'] == null ||
          _list(branch[group.node]['inputs']['loras']) != null)
        (
          node: group.node,
          type: group.type,
          modelOnly: group.modelOnly,
          manager: true,
        ),
  ];
  if (manager.isNotEmpty) return manager;
  return [
    for (final entry in branch.entries)
      if (_nativeTargets.contains(entry.value['class_type']) &&
          _link(entry.value['inputs']['model']) != null)
        (
          node: entry.key,
          type: entry.value['class_type'] as String,
          modelOnly: true,
          manager: false,
        ),
  ];
}

void applyComfyUIWorkflowLoraAdditions(
  Map<String, dynamic> branch,
  Iterable<ComfyUIWorkflowLoraAddition> additions,
) {
  if (additions.isEmpty) return;
  final targets = {
    for (final target in comfyUIWorkflowLoraTargets(branch))
      target.node: target,
  };
  final applied = <(String, String)>{};
  final touchedManagerNodes = <String>{};
  var nextId = 0;
  for (final addition in additions) {
    // Older drafts and snapshots can contain ordinary LoRA entries without an
    // imported-graph target, which previously had no effect on that graph.
    final node = addition.node;
    if (node == null) continue;
    final target = targets[node];
    if (target == null ||
        addition.name.trim().isEmpty ||
        !validComfyUIWorkflowLoraWeight(addition.model) ||
        (!target.modelOnly && !validComfyUIWorkflowLoraWeight(addition.clip))) {
      throw FormatException('Invalid workflow LoRA target or weights (#$node)');
    }
    final identity = comfyUIWorkflowLoraIdentity(addition.name);
    if (!applied.add((node, identity))) continue;
    final inputs = branch[node]['inputs'] as Map;
    if (target.manager) {
      final stored = inputs['loras'];
      final items = [...?_list(stored)];
      if (items.whereType<Map>().any((item) {
        final name = item['name'];
        return name is String && comfyUIWorkflowLoraIdentity(name) == identity;
      })) {
        continue;
      }
      items.add({
        'name': identity,
        'strength': addition.model,
        if (!target.modelOnly) 'clipStrength': addition.clip,
        'active': true,
      });
      inputs['loras'] = stored is List
          ? items
          : {...?stored as Map?, '__value__': items};
      touchedManagerNodes.add(node);
    } else {
      late String loader;
      do {
        loader = (++nextId).toString();
      } while (branch.containsKey(loader));
      branch[loader] = {
        'class_type': 'LoraLoaderModelOnly',
        'inputs': {
          'model': inputs['model'],
          'lora_name': addition.name,
          'strength_model': addition.model,
        },
      };
      inputs['model'] = [loader, 0];
    }
  }
  for (final nodeId in touchedManagerNodes) {
    final inputs = branch[nodeId]?['inputs'];
    if (inputs is Map) _syncLoraManagerText(inputs);
  }
}

String? _link(Object? value) =>
    value is List && value.length == 2 && value[0] is String && value[1] is int
    ? value.first as String
    : null;

List? _list(Object? value) {
  if (value is Map) value = value['__value__'];
  return value is List && _link(value) == null ? value : null;
}

double? _weight(Object? value) {
  final number = switch (value) {
    final num number => number.toDouble(),
    final String text => double.tryParse(text.trim()),
    _ => null,
  };
  return number != null && number.isFinite ? number : null;
}

Iterable<String> _stackers(Map<String, dynamic> graph, String id) sync* {
  final pending = [id];
  final visited = <String>{};
  while (pending.isNotEmpty) {
    final current = pending.removeLast();
    if (!visited.add(current)) continue;
    final node = graph[current];
    if (node is! Map) continue;
    if (node['class_type'] == _stacker) yield current;
    final inputs = node['inputs'];
    if (inputs is Map) {
      for (final value in inputs.values) {
        if (_link(value) case final next?) {
          pending.add(next);
        } else if (value is Map) {
          if (_link(value['__value__']) case final next?) pending.add(next);
        }
      }
    }
  }
}

bool _modelOnly(Map<String, dynamic> graph, Map inputs, {String? type}) {
  if (type == 'LoraLoaderModelOnly') return true;
  if (type == _stacker) return false;
  final visited = <String>{};
  var upstream = _link(inputs['model']);
  if (inputs['clip'] == null) return true;
  while (upstream != null && visited.add(upstream)) {
    final node = graph[upstream];
    if (node is! Map) break;
    if ((node['class_type'] as String? ?? '').toLowerCase().contains(
      'nunchaku',
    )) {
      return true;
    }
    final connected = node['inputs'];
    upstream = connected is Map ? _link(connected['model']) : null;
  }
  return false;
}

List<ComfyUIWorkflowLoraGroup> comfyUIWorkflowLoraGroups(
  Map<String, dynamic> branch,
) {
  final consumers = <String, List<bool>>{};
  for (final entry in branch.entries) {
    final node = entry.value as Map;
    if (node['class_type'] != _loader) continue;
    final inputs = node['inputs'] as Map;
    final only = _modelOnly(branch, inputs, type: _loader);
    final stackSource = _link(inputs['lora_stack']) ??
        (inputs['loras'] is Map ? _link((inputs['loras'] as Map)['__value__']) : null);
    if (stackSource != null) {
      for (final stacker in _stackers(branch, stackSource)) {
        consumers.putIfAbsent(stacker, () => []).add(only);
      }
    }
  }
  return [
    for (final entry in branch.entries)
      if (entry.value['class_type'] == _loader ||
          entry.value['class_type'] == _stacker ||
          consumers.containsKey(entry.key))
        _readGroup(branch, entry.key, consumers[entry.key]),
  ];
}

ComfyUIWorkflowLoraGroup _readGroup(
  Map<String, dynamic> graph,
  String id,
  List<bool>? consumers,
) {
  final node = graph[id] as Map;
  final type = node['class_type'] as String;
  final inputs = node['inputs'] as Map;
  final raw = inputs['loras'];
  final list = _list(raw) ?? const [];
  final modelOnly = switch (type) {
    _stacker => consumers != null && consumers.isNotEmpty
        ? consumers.every((only) => only)
        : false,
    _ => consumers?.every((only) => only) ??
        _modelOnly(graph, inputs, type: type),
  };
  return (
    node: id,
    type: type,
    source:
        _link(raw is Map ? raw['__value__'] : raw) ??
        (list.isEmpty ? _link(inputs['lora_stack']) : null),
    modelOnly: modelOnly,
    entries: [
      for (final (index, item) in list.indexed)
        if (item case {
          'name': final String name,
          'strength': final strength,
        } when _weight(strength) != null)
          ComfyUIWorkflowLora(
            key: (node: id, index: index, name: name),
            model: _weight(strength)!,
            clip: _weight(item['clipStrength']),
            active: item['active'] != false,
            locked: item['locked'] == true,
          ),
    ],
  );
}

const comfyUIWorkflowLoraMin = -10.0;
const comfyUIWorkflowLoraMax = 10.0;

bool validComfyUIWorkflowLoraWeight(double value) =>
    value.isFinite &&
    value >= comfyUIWorkflowLoraMin &&
    value <= comfyUIWorkflowLoraMax;

String? comfyUIWorkflowNodeTitle(Map<String, dynamic> branch, String nodeId) {
  final node = branch[nodeId];
  if (node is! Map) return null;
  final meta = node['_meta'];
  if (meta is! Map) return null;
  final title = meta['title'];
  if (title is! String) return null;
  final trimmed = title.trim();
  return trimmed.isEmpty ? null : trimmed;
}

String comfyUIWorkflowNodeLabel(
  Map<String, dynamic> branch,
  String nodeId,
  String type,
) {
  final title = comfyUIWorkflowNodeTitle(branch, nodeId);
  return title != null && title != type ? '#$nodeId · $title' : '#$nodeId · $type';
}

void applyComfyUIWorkflowLoraEdits(
  WorkflowTemplate template,
  Map<String, dynamic> executable,
  Iterable<ComfyUIWorkflowLoraEdit> edits,
) {
  if (edits.isEmpty) return;
  final groups = {
    for (final group in comfyUIWorkflowLoraGroups(executable))
      group.node: group,
  };
  final removals = <String, Set<int>>{};
  final touchedNodes = <String>{};
  for (final edit in edits) {
    if (edit.templateId != template.id || edit.version != template.version) {
      continue;
    }
    final group = groups[edit.key.node];
    final item = group?.entries
        .where((item) => item.key == edit.key)
        .firstOrNull;
    if (group == null || item == null || item.locked) continue;
    final inputs = executable[edit.key.node]['inputs'] as Map;
    final list = _list(inputs['loras'])!;
    if (edit.removed) {
      removals.putIfAbsent(edit.key.node, () => {}).add(edit.key.index);
      touchedNodes.add(edit.key.node);
      continue;
    }
    final entry = list[edit.key.index] as Map;
    var changed = false;
    if (edit.model case final model?
        when validComfyUIWorkflowLoraWeight(model)) {
      entry['strength'] = entry['strength'] is String
          ? model.toString()
          : model;
      changed = true;
    }
    if (edit.clip case final clip?
        when !group.modelOnly && validComfyUIWorkflowLoraWeight(clip)) {
      entry['clipStrength'] = entry['clipStrength'] is String
          ? clip.toString()
          : clip;
      changed = true;
    }
    if (edit.active case final enabled?) {
      entry['active'] = enabled;
      changed = true;
    }
    if (changed) touchedNodes.add(edit.key.node);
  }
  for (final entry in removals.entries) {
    final inputs = executable[entry.key]['inputs'] as Map;
    final list = _list(inputs['loras'])!;
    final indices = entry.value.toList()..sort((a, b) => b.compareTo(a));
    for (final index in indices) {
      if (index >= 0 && index < list.length) {
        list.removeAt(index);
      }
    }
  }
  for (final nodeId in touchedNodes) {
    final inputs = executable[nodeId]?['inputs'];
    if (inputs is Map) _syncLoraManagerText(inputs);
  }
}

String _formatLoraManagerWeight(double value) {
  final rounded = (value * 1000).roundToDouble() / 1000;
  final fixed2 = rounded.toStringAsFixed(2);
  if ((double.parse(fixed2) - rounded).abs() < 1e-6) return fixed2;
  return rounded.toString();
}

/// Keeps `LoraManager`'s `<lora:...>` `text` widget aligned with active entries
/// in `inputs['loras']` so deleted or disabled template LoRAs do not linger in
/// submitted ComfyUI prompts or PNG metadata.
void _syncLoraManagerText(Map inputs) {
  final rawText = inputs['text'];
  if (rawText is! String) return;
  final list = _list(inputs['loras']);
  if (list == null) return;
  final base = extractComfyUIPromptLoras(rawText).cleanedPrompt.trim();
  final tags = <String>[];
  for (final entry in list.whereType<Map>()) {
    if (entry['active'] == false) continue;
    final rawName = entry['name'];
    if (rawName is! String || rawName.trim().isEmpty || rawName == 'None') {
      continue;
    }
    final stem = p.posix.basename(comfyUIWorkflowLoraIdentity(rawName));
    if (stem.isEmpty) continue;
    final model = _weight(entry['strength'] ?? entry['model_strength']) ?? 1.0;
    final clip = _weight(entry['clipStrength'] ?? entry['clip_strength']);
    final modelText = _formatLoraManagerWeight(model);
    if (clip != null && (clip - model).abs() > 1e-6) {
      tags.add('<lora:$stem:$modelText:${_formatLoraManagerWeight(clip)}>');
    } else {
      tags.add('<lora:$stem:$modelText>');
    }
  }
  final tagText = tags.join(' ');
  inputs['text'] = base.isEmpty
      ? tagText
      : (tagText.isEmpty ? base : '$base $tagText');
}

final _promptLoraTagPattern = RegExp(
  r'<lora:([^:<>]+):([+-]?(?:\d+\.?\d*|\.\d+))(?::([+-]?(?:\d+\.?\d*|\.\d+)))?(?::[^<>]*)?\s*>',
  caseSensitive: false,
);

/// Extracts inline `<lora:name:model[:clip]>` tags from prompt text and returns
/// cleaned prompt text with orphaned delimiters around removed tags collapsed.
({List<ComfyUILora> loras, String cleanedPrompt}) extractComfyUIPromptLoras(
  String prompt,
) {
  final matches = _promptLoraTagPattern.allMatches(prompt).toList();
  if (matches.isEmpty) {
    return (loras: const [], cleanedPrompt: prompt);
  }
  final loras = <ComfyUILora>[];
  final buffer = StringBuffer();
  var cursor = 0;
  for (final match in matches) {
    buffer.write(prompt.substring(cursor, match.start));
    cursor = match.end;
    final rawName = match.group(1)?.trim() ?? '';
    if (rawName.isEmpty || rawName == 'None') continue;
    final model = double.tryParse(match.group(2) ?? '');
    if (model == null || !model.isFinite) continue;
    final clip = match.group(3) != null
        ? (double.tryParse(match.group(3)!) ?? model)
        : model;
    loras.add(
      ComfyUILora(
        name: rawName,
        modelStrength: model,
        clipStrength: clip.isFinite ? clip : model,
      ),
    );
  }
  buffer.write(prompt.substring(cursor));
  final cleaned = buffer
      .toString()
      .replaceAll(RegExp(r'[ \t]*,[ \t]*(?:,[ \t]*)+'), ', ')
      .replaceAll(RegExp(r'^\s*[,，]\s*'), '')
      .replaceAll(RegExp(r'\s*[,，]\s*$'), '')
      .replaceAll(RegExp(r' {2,}'), ' ')
      .trim();
  return (loras: List.unmodifiable(loras), cleanedPrompt: cleaned);
}

/// Extracts configured LoRAs from a single ComfyUI graph node, supporting native
/// `LoraLoader`, `LoraLoaderModelOnly`, `LoraManager`, and `rgthree` loaders.
Iterable<ComfyUILora> extractComfyUINodeLoras(
  Map node, {
  bool includeInactive = false,
}) sync* {
  final inputs = node['inputs'];
  if (inputs is! Map) return;
  final type = node['class_type'];
  if (type == 'LoraLoader' || type == 'LoraLoaderModelOnly') {
    if (inputs['lora_name'] case final String name
        when name.isNotEmpty && name != 'None') {
      final model = (inputs['strength_model'] as num?)?.toDouble() ?? 1;
      final clip = type == 'LoraLoaderModelOnly'
          ? model
          : (inputs['strength_clip'] as num?)?.toDouble() ?? 1;
      yield ComfyUILora(
        name: name,
        modelStrength: model,
        clipStrength: clip,
      );
    }
    return;
  }
  if (type == _loader || type == _stacker) {
    final list = _list(inputs['loras']);
    if (list == null) return;
    for (final entry in list.whereType<Map>()) {
      final active = entry['active'] != false;
      if (!includeInactive && !active) continue;
      final name = entry['name'];
      if (name is! String || name.trim().isEmpty || name == 'None') continue;
      final model = _weight(entry['strength'] ?? entry['model_strength']) ?? 1;
      final clip =
          _weight(entry['clipStrength'] ?? entry['clip_strength']) ?? model;
      yield ComfyUILora(
        name: name.trim(),
        modelStrength: model,
        clipStrength: clip,
        active: active,
      );
    }
    return;
  }
  if (type == 'Power Lora Loader (rgthree)') {
    for (final entry in inputs.values.whereType<Map>()) {
      final active = entry['on'] == true;
      if (!includeInactive && !active) continue;
      if (entry['lora'] case final String name
          when name.isNotEmpty && name != 'None') {
        final model = (entry['strength'] as num?)?.toDouble() ?? 1;
        final clip = (entry['strengthTwo'] as num?)?.toDouble() ?? model;
        yield ComfyUILora(
          name: name,
          modelStrength: model,
          clipStrength: clip,
          active: active,
        );
      }
    }
  }
}

/// Deduplicates LoRAs by normalized identity, preferring earlier entries.
List<ComfyUILora> mergeComfyUILoras(
  Iterable<ComfyUILora> primary,
  Iterable<ComfyUILora> secondary,
) {
  final merged = <String, ComfyUILora>{};
  for (final lora in [...primary, ...secondary]) {
    final key = comfyUIWorkflowLoraIdentity(lora.name);
    if (key.isEmpty) continue;
    merged.putIfAbsent(key, () => lora);
  }
  return List.unmodifiable(merged.values);
}
