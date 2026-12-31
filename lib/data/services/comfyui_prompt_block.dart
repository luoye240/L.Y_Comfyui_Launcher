enum ComfyUIBlockCategory { quality, photography, lighting }

enum ComfyUIBlockPolarity { positive, negative }

class ComfyUIPromptBlock {
  const ComfyUIPromptBlock({
    required this.id,
    required this.category,
    required this.name,
    required this.text,
    this.polarity = ComfyUIBlockPolarity.positive,
    this.previewPath,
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
  final ComfyUIBlockPolarity polarity;
  final String? previewPath;
  final List<String>? atoms;
  final List<String> negative;
  final String? folder, icon, look;
  final Map<String, int> tags;
  final bool favorite;
  final int? color;
  final DateTime? createdAt, updatedAt, usedAt;
  final int uses;

  bool get isNegative => polarity == ComfyUIBlockPolarity.negative;

  String get effectiveText {
    final clean = text.trim();
    if (clean.isNotEmpty) return text;
    if (negative.isNotEmpty) return negative.join(', ');
    return '';
  }

  factory ComfyUIPromptBlock.fromJson(Map<String, dynamic> data) {
    DateTime? time(String key) => DateTime.tryParse(data[key] as String? ?? '');
    final text = data['text'] as String? ?? '';
    final negList = (data['negative'] as List? ?? []).whereType<String>().toList();
    final rawPolarity = data['polarity'];
    final polarity = rawPolarity == 'negative'
        ? ComfyUIBlockPolarity.negative
        : rawPolarity == 'positive'
        ? ComfyUIBlockPolarity.positive
        : (text.trim().isEmpty && negList.isNotEmpty
              ? ComfyUIBlockPolarity.negative
              : ComfyUIBlockPolarity.positive);
    final rawPreview = data['preview_path'] is String
        ? (data['preview_path'] as String).trim()
        : '';
    return ComfyUIPromptBlock(
      id: data['id'] as String,
      category: ComfyUIBlockCategory.values.byName(
        (data['category'] as String?) ?? ComfyUIBlockCategory.quality.name,
      ),
      name: data['name'] as String,
      text: text,
      polarity: polarity,
      previewPath: rawPreview.isEmpty ? null : rawPreview,
      atoms: (data['atoms'] as List?)?.whereType<String>().toList(),
      negative: negList,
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
    'polarity': polarity.name,
    if (previewPath case final path?) 'preview_path': path,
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
