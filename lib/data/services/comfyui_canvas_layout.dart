import 'dart:ui';

class ComfyUICanvasLayout {
  ComfyUICanvasLayout({
    Map<String, Offset> positions = const {},
    List<String> compared = const [],
    this.selected,
    this.center = const Offset(142, 146),
    this.scale = 1,
  }) : positions = Map.unmodifiable(positions),
       compared = List.unmodifiable(compared);

  static const tileSize = Size(284, 292);
  static const gap = 24.0;

  final Map<String, Offset> positions;
  final List<String> compared;
  final String? selected;
  final Offset center;
  final double scale;

  Rect tile(String id) => positions[id]! & tileSize;

  ComfyUICanvasLayout place(String id, {bool focus = true}) {
    if (positions.containsKey(id)) {
      return focus ? select(id, focus: true) : this;
    }
    final occupied = positions.keys.map(tile).toList();
    final rowHeight = tileSize.height + gap;
    final columnWidth = tileSize.width + gap;
    // A moved tile can overlap at most two rows and two columns of the grid.
    for (var i = 0; i <= occupied.length * 4; i++) {
      final position = Offset((i % 3) * columnWidth, (i ~/ 3) * rowHeight);
      if (!occupied.any(
        (rect) => rect.inflate(gap / 2).overlaps(position & tileSize),
      )) {
        final result = _copy(positions: {...positions, id: position});
        return focus ? result.select(id, focus: true) : result;
      }
    }
    throw StateError('No free canvas position.');
  }

  ComfyUICanvasLayout select(String id, {bool focus = false}) =>
      !positions.containsKey(id)
      ? this
      : _copy(selected: id, center: focus ? tile(id).center : null);

  ComfyUICanvasLayout move(String id, Offset position) =>
      !positions.containsKey(id)
      ? this
      : _copy(positions: {...positions, id: position});

  ComfyUICanvasLayout remove(String id) =>
      retaining(positions.keys.where((entry) => entry != id).toSet());

  ComfyUICanvasLayout retaining(Set<String> ids) {
    final kept = {
      for (final entry in positions.entries)
        if (ids.contains(entry.key)) entry.key: entry.value,
    };
    return ComfyUICanvasLayout(
      positions: kept,
      compared: compared.where(kept.containsKey).toList(),
      selected: kept.containsKey(selected) ? selected : kept.keys.lastOrNull,
      center: center,
      scale: scale,
    );
  }

  ComfyUICanvasLayout toggleComparison(String id) {
    if (!positions.containsKey(id)) return this;
    final next = compared.contains(id)
        ? compared.where((entry) => entry != id).toList()
        : [...compared.skip(compared.length == 2 ? 1 : 0), id];
    return _copy(compared: next);
  }

  ComfyUICanvasLayout endComparison() => _copy(compared: const []);

  ComfyUICanvasLayout view(Offset center, double scale) =>
      _copy(center: center, scale: scale);

  ComfyUICanvasLayout _copy({
    Map<String, Offset>? positions,
    List<String>? compared,
    String? selected,
    Offset? center,
    double? scale,
  }) => ComfyUICanvasLayout(
    positions: positions ?? this.positions,
    compared: compared ?? this.compared,
    selected: selected ?? this.selected,
    center: center ?? this.center,
    scale: scale ?? this.scale,
  );

  factory ComfyUICanvasLayout.fromJson(Map<String, dynamic> json) {
    Offset? offset(Object? value) => switch (value) {
      [final num x, final num y] when x.isFinite && y.isFinite => Offset(
        x.toDouble(),
        y.toDouble(),
      ),
      _ => null,
    };
    final raw = json['positions'];
    final positions = {
      if (raw is Map)
        for (final entry in raw.entries)
          if (entry.key is String && offset(entry.value) != null)
            entry.key as String: offset(entry.value)!,
    };
    final compared = json['compared'];
    final scale = json['scale'];
    final selected = json['selected'];
    return ComfyUICanvasLayout(
      positions: positions,
      compared: compared is List
          ? compared
                .whereType<String>()
                .where(positions.containsKey)
                .toSet()
                .take(2)
                .toList()
          : const [],
      selected: selected is String && positions.containsKey(selected)
          ? selected
          : positions.keys.lastOrNull,
      center: offset(json['center']) ?? const Offset(142, 146),
      scale: scale is num && scale.isFinite
          ? scale.clamp(0.0001, 8).toDouble()
          : 1,
    );
  }

  Map<String, Object?> toJson() => {
    'positions': {
      for (final entry in positions.entries)
        entry.key: [entry.value.dx, entry.value.dy],
    },
    'compared': compared,
    'selected': selected,
    'center': [center.dx, center.dy],
    'scale': scale,
  };
}
