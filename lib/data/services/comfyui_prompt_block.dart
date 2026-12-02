enum ComfyUIBlockCategory { quality, photography, lighting }

class ComfyUIPromptBlock {
  const ComfyUIPromptBlock({
    required this.id,
    required this.category,
    required this.name,
    required this.text,
    this.atoms,
    this.negative = const [],
    this.folder,
    this.tags = const {},
    this.favorite = false,
    this.color,
    this.icon,
    this.look,
    this.createdAt,
    this.updatedAt,
    this.usedAt,
    this.uses = 0,
  });

  final String id, name, text;
  final ComfyUIBlockCategory category;
  final List<String>? atoms;
  final List<String> negative;
  final String? folder, icon, look;
  final Map<String, int> tags;
  final bool favorite;
  final int? color;
  final DateTime? createdAt, updatedAt, usedAt;
  final int uses;

  factory ComfyUIPromptBlock.fromJson(Map<String, dynamic> data) {
    DateTime? time(String key) => DateTime.tryParse(data[key] as String? ?? '');
    return ComfyUIPromptBlock(
      id: data['id'] as String,
      category: ComfyUIBlockCategory.values.byName(data['category'] as String),
      name: data['name'] as String,
      text: data['text'] as String,
      atoms: (data['atoms'] as List?)?.whereType<String>().toList(),
      negative: (data['negative'] as List? ?? []).whereType<String>().toList(),
      folder: data['folder'] as String?,
      tags: (data['tags'] as Map? ?? {}).cast<String, int>(),
      favorite: data['favorite'] == true,
      color: data['color'] as int?,
      icon: data['icon'] as String?,
      look: data['look'] as String?,
      createdAt: time('created'),
      updatedAt: time('updated'),
      usedAt: time('used'),
      uses: data['uses'] as int? ?? 0,
    );
  }

  Map<String, Object> toJson() => {
    'id': id,
    'category': category.name,
    'name': name,
    'text': text,
    if (atoms case final list?) 'atoms': list,
    if (negative.isNotEmpty) 'negative': negative,
    if (folder case final value?) 'folder': value,
    if (tags.isNotEmpty) 'tags': tags,
    if (favorite) 'favorite': true,
    if (color case final value?) 'color': value,
    if (icon case final value?) 'icon': value,
    if (look case final value?) 'look': value,
    if (createdAt case final value?) 'created': value.toIso8601String(),
    if (updatedAt case final value?) 'updated': value.toIso8601String(),
    if (usedAt case final value?) 'used': value.toIso8601String(),
    if (uses > 0) 'uses': uses,
  };

  ComfyUIPromptBlock patch(Map<String, Object?> changes) =>
      ComfyUIPromptBlock.fromJson({...toJson(), ...changes});
}
