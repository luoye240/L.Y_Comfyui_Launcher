import '../../core/comfyui/comfyui_text_to_image.dart';

import 'comfyui_combo_effect.dart';

class ComfyUILoraCombo {
  const ComfyUILoraCombo({
    required this.id,
    required this.name,
    required this.loras,
    this.description = '',
    this.previewPath,
    this.folder,
    this.tags = const {},
    this.favorite = false,
    this.color,
    this.createdAt,
    this.updatedAt,
    this.usedAt,
    this.uses = 0,
    this.effects = const [],
  });

  final String id;
  final String name;
  final List<ComfyUILora> loras;
  final String description;
  final String? previewPath;
  final String? folder;
  final Map<String, int> tags;
  final bool favorite;
  final int? color;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? usedAt;
  final int uses;
  final List<ComboEffect> effects;

  List<ComfyUILora> get activeLoras => [
    for (final lora in loras)
      if (lora.active && lora.name.trim().isNotEmpty) lora,
  ];

  factory ComfyUILoraCombo.fromJson(Map<String, dynamic> data) {
    DateTime? time(String key) => DateTime.tryParse(data[key] as String? ?? '');
    final rawPreview = data['preview_path'] is String
        ? (data['preview_path'] as String).trim()
        : '';
    return ComfyUILoraCombo(
      id: data['id'] as String,
      name: data['name'] as String,
      loras: [
        for (final item in (data['loras'] as List? ?? []).whereType<Map>())
          ComfyUILora.fromJson(item.cast<String, dynamic>()),
      ],
      description: (data['description'] as String?) ?? '',
      previewPath: rawPreview.isEmpty ? null : rawPreview,
      folder: data['folder'] as String?,
      tags: (data['tags'] as Map? ?? {}).cast<String, int>(),
      favorite: data['favorite'] == true,
      color: data['color'] as int?,
      createdAt: time('created'),
      updatedAt: time('updated'),
      usedAt: time('used'),
      uses: data['uses'] as int? ?? 0,
      effects: ComboEffect.read(data['effects']).toList(),
    );
  }

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'loras': loras.map((lora) => lora.toJson()).toList(),
    if (description.trim().isNotEmpty) 'description': description,
    if (previewPath case final path?) 'preview_path': path,
    if (folder case final value?) 'folder': value,
    if (tags.isNotEmpty) 'tags': tags,
    if (favorite) 'favorite': true,
    if (color case final value?) 'color': value,
    if (createdAt case final value?) 'created': value.toIso8601String(),
    if (updatedAt case final value?) 'updated': value.toIso8601String(),
    if (usedAt case final value?) 'used': value.toIso8601String(),
    if (uses > 0) 'uses': uses,
    if (effects.isNotEmpty) 'effects': [for (final e in effects) e.toJson()],
  };

  ComfyUILoraCombo patch(Map<String, Object?> changes) =>
      ComfyUILoraCombo.fromJson({...toJson(), ...changes});
}
