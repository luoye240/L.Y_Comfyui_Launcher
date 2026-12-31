import '../../core/comfyui/comfyui_lora_fingerprint.dart';
import '../../core/comfyui/comfyui_text_to_image.dart';
import '../../core/comfyui/comfyui_workflow_loras.dart';

enum ComboMatch { same, variant, unrelated }

/// Order, multiplicity and both strengths matter. Never infer a rename
/// just because two files in different folders have the same basename.
ComboMatch matchComboRecipe(
  List<ComfyUILora> recipe,
  List<ComfyUILora> result,
  ComfyUILoraFingerprintIndex index,
) {
  String key(ComfyUILora item) {
    final hash =
        normalizeComfyUILoraSha256(item.sha256) ??
        index.exactHashFor(item.name);
    return hash == null
        ? 'path:${comfyUIWorkflowLoraIdentity(item.name)}'
        : 'hash:$hash';
  }

  final a = recipe.where((e) => e.active).toList();
  final b = result.where((e) => e.active).toList();
  if (a.isEmpty || a.length != b.length) return ComboMatch.unrelated;
  final remaining = b.map(key).toList();
  var same = true;
  for (final (i, item) in a.indexed) {
    if (!remaining.remove(key(item))) return ComboMatch.unrelated;
    if (key(item) != key(b[i]) ||
        item.modelStrength != b[i].modelStrength ||
        item.clipStrength != b[i].clipStrength) {
      same = false;
    }
  }
  return same ? ComboMatch.same : ComboMatch.variant;
}

/// Stable scene/tag indices are stored instead of localized captions.
class ComboEffect {
  const ComboEffect({
    required this.task,
    required this.seed,
    required this.recipe,
    this.scene,
    this.tags = const {},
    this.star = false,
  });
  final String task;
  final int seed;
  final List<ComfyUILora> recipe;
  final int? scene;
  final Set<int> tags;
  final bool star;
  Map<String, dynamic> toJson() => {
    'task': task,
    'seed': seed,
    'recipe': [for (final l in recipe) l.toJson()],
    if (scene != null) 'scene': scene,
    'tags': tags.toList(),
    'star': star,
  };
  static Iterable<ComboEffect> read(Object? raw) sync* {
    if (raw is! List) return;
    final seen = <String>{};
    for (final row in raw.whereType<Map>()) {
      try {
        final item = ComboEffect(
          task: row['task'] as String,
          seed: row['seed'] as int,
          recipe: [
            for (final entry in row['recipe'] as List)
              ComfyUILora.fromJson((entry as Map).cast<String, dynamic>()),
          ],
          scene: row['scene'] as int?,
          tags: (row['tags'] as List).whereType<int>().toSet(),
          star: row['star'] == true,
        );
        if (item.task.isNotEmpty &&
            item.recipe.isNotEmpty &&
            seen.add(item.task)) {
          yield item;
        }
      } on Object {
        continue;
      }
    }
  }
}
