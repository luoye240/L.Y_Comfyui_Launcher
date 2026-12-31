import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:synchronized/synchronized.dart';
import '../../core/comfyui/comfyui_files.dart';
import '../../core/comfyui/comfyui_text_to_image.dart';
import '../../core/comfyui/comfyui_workflow_loras.dart';
import '../../core/comfyui/workflow_template.dart';

/// Only fields shown in the sampling editor are replayable. Never serialize
/// ComfyUITextToImageParameters here: it includes prompts and reference images.
class WorkflowRecipe {
  WorkflowRecipe({
    required this.name,
    required this.scope,
    required Map<String, Object?> sampling,
    required Map<String, Map<String, Object?>> nodes,
    required this.loras,
    required this.edits,
  }) : sampling = _sample(sampling),
       nodes = {for (final n in nodes.entries) n.key: _sample(n.value)};
  final String name, scope;
  final Map<String, Object?> sampling;
  final Map<String, Map<String, Object?>> nodes;
  final List<ComfyUILora> loras;
  final List<ComfyUIWorkflowLoraEdit> edits;
  static Map<String, Object?> _sample(Map<String, Object?> v) {
    final data = <String, Object?>{};
    for (final e in v.entries) {
      switch (e.key) {
        case 'steps':
        case 'seed':
          if (e.value is! int)
            throw const FormatException('Invalid sampler integer');
          if (e.key == 'steps' && (e.value as int) <= 0)
            throw const FormatException('Invalid steps');
        case 'cfg':
          if (e.value is! num || !(e.value as num).isFinite)
            throw const FormatException('Invalid CFG');
        case 'random_seed':
          if (e.value is! bool)
            throw const FormatException('Invalid seed mode');
        case 'sampler':
        case 'scheduler':
          if (e.value is! String || (e.value as String).isEmpty)
            throw const FormatException('Invalid sampler choice');
        default:
          continue;
      }
      data[e.key] = e.value;
    }
    return data;
  }

  /// Canonical graph and semantic slot-binding identity. A display-name edit
  /// must not orphan a recipe; changing a link, binding or template version must.
  static String scopeFor(WorkflowTemplate t) {
    Object? canonical(Object? o) {
      if (o is List) return o.map(canonical).toList();
      if (o is Map)
        return {
          for (final k in o.keys.map((x) => x as String).toList()..sort())
            k: canonical(o[k]),
        };
      return o;
    }

    final manifest = Map<String, dynamic>.from(t.toManifestJson())
      ..remove('name')
      ..remove('description');
    final digest = sha256.convert(
      utf8.encode(jsonEncode(canonical([t.workflowJson, manifest]))),
    );
    return '${t.id}@${t.version}:$digest';
  }

  Map<String, Object?> toJson() => {
    'scope': scope,
    'name': name,
    'sampling': sampling,
    'nodes': nodes,
    'loras': loras.map((x) => x.toJson()).toList(),
    'edits': edits.map((x) => x.toJson()).toList(),
  };
  factory WorkflowRecipe.fromJson(Map<String, dynamic> j) => WorkflowRecipe(
    scope: j['scope'] as String,
    name: j['name'] as String,
    sampling: Map<String, Object?>.from(j['sampling'] as Map),
    nodes: {
      for (final n in (j['nodes'] as Map).entries)
        n.key as String: Map<String, Object?>.from(n.value as Map),
    },
    loras: (j['loras'] as List)
        .map((x) => ComfyUILora.fromJson(Map<String, dynamic>.from(x as Map)))
        .toList(),
    edits: ComfyUIWorkflowLoraEdit.readList(j['edits']).toList(),
  );
}

class WorkflowRecipeStore {
  WorkflowRecipeStore(Directory dir)
    : file = File('${dir.path}/workflow-recipes-v1.json');
  final File file;
  final _lock = Lock();
  Future<List<WorkflowRecipe>> _read() async {
    if (!await file.exists()) return [];
    final data = jsonDecode(await file.readAsString());
    if (data is! Map || data['version'] != 1 || data['recipes'] is! List)
      throw const FormatException('Unsupported recipe file');
    return (data['recipes'] as List)
        .map((x) => WorkflowRecipe.fromJson(x as Map<String, dynamic>))
        .toList();
  }

  Future<List<WorkflowRecipe>> list(String scope) => _lock.synchronized(
    () async => (await _read()).where((x) => x.scope == scope).toList(),
  );
  Future<void> add(WorkflowRecipe recipe) => _lock.synchronized(() async {
    final all = await _read();
    if (recipe.name.trim().isEmpty ||
        recipe.name.length > 100 ||
        all.any(
          (x) =>
              x.scope == recipe.scope &&
              x.name.toLowerCase() == recipe.name.toLowerCase(),
        ))
      throw const FormatException('duplicate_or_empty');
    all.add(recipe);
    await _write(all);
  });
  Future<void> remove(String scope, String name) =>
      _lock.synchronized(() async {
        final all = await _read();
        all.removeWhere((x) => x.scope == scope && x.name == name);
        await _write(all);
      });
  Future<void> _write(List<WorkflowRecipe> all) => writeComfyUIFile(
    file,
    utf8.encode(
      jsonEncode({
        'version': 1,
        'recipes': all.map((x) => x.toJson()).toList(),
      }),
    ),
  );
}
