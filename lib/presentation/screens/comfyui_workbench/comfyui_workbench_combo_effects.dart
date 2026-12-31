part of 'comfyui_workbench.dart';

extension _ComboEffects on ComfyUIWorkbenchState {
  Future<List<ComboEffect>?> _comboEffects(ComfyUILoraCombo combo) async {
    final l = context.l10n;
    final scenes = l.effectScenes.split(','), tags = l.labTags.split(',');
    final saved = {for (final e in combo.effects) e.task: e};
    final history = <String, ComfyUIGenerationRecord>{};
    final recipes = <String, List<ComfyUILora>>{};
    ComboMatch match(List<ComfyUILora> values) =>
        matchComboRecipe(combo.activeLoras, values, _loraFingerprints);
    for (final work in _works.items) {
      final r = work.record;
      if (work.isExternal ||
          r.outputPath == null ||
          r.missingParameters.isNotEmpty) {
        continue;
      }
      final active = r.parameters.importedWorkflow == null
          ? r.parameters.loras.where((e) => e.active).toList()
          : [
              for (final node in work.branch.values.whereType<Map>())
                ...extractComfyUINodeLoras(node).where((e) => e.active),
            ];
      if (match(active) == ComboMatch.unrelated) continue;
      history[work.id] = r;
      recipes[work.id] = active;
    }
    final ids = {...saved.keys, ...history.keys}.toList();
    final selected = <String>[];
    final kind = {
      for (final id in ids)
        id: history.containsKey(id)
            ? match(saved[id]?.recipe ?? recipes[id]!)
            : ComboMatch.unrelated,
    };
    int rank(String id) => (saved[id]?.star == true ? 0 : 3) + kind[id]!.index;
    ids.sort((a, b) => rank(a).compareTo(rank(b)));
    String weights(List<ComfyUILora> values) => values
        .map(
          (v) =>
              '${p.basename(v.name)}  M ${v.modelStrength} / CLIP ${v.clipStrength}',
        )
        .join('  ·  ');
    return showDialog<List<ComboEffect>>(
      context: context,
      barrierDismissible: false,
      builder: (d) => StatefulBuilder(
        builder: (ctx, refresh) {
          final exact = saved.values.where(
            (e) => kind[e.task] == ComboMatch.same && e.tags.isNotEmpty,
          );
          final evidence = <String>[];
          for (final (i, scene) in scenes.indexed) {
            final rows = exact.where((e) => e.scene == i).toList();
            if (rows.isEmpty) continue;
            final counts = [
              for (final (k, tag) in tags.indexed)
                if (rows.any((e) => e.tags.contains(k)))
                  '$tag ${rows.where((e) => e.tags.contains(k)).length}/${rows.length}',
            ];
            evidence.add('$scene  ·  ${counts.join("   ")}');
          }
          Widget card(String id) {
            final r = history[id];
            final old = saved[id];
            final recipe = old?.recipe ?? recipes[id]!;
            final star = old?.star ?? false;
            final labels = old?.tags ?? const <int>{};
            final scene = old?.scene;
            void edit({
              bool? pin,
              Set<int>? values,
              int? category,
              bool clear = false,
            }) {
              final next = ComboEffect(
                task: id,
                seed: old?.seed ?? r!.parameters.seed,
                recipe: recipe,
                star: pin ?? star,
                scene: clear ? null : category ?? scene,
                tags: values ?? labels,
              );
              refresh(() {
                if (!next.star && next.scene == null && next.tags.isEmpty) {
                  saved.remove(id);
                } else {
                  saved[id] = next;
                }
              });
            }

            final description = switch (kind[id]!) {
              ComboMatch.same => l.effectSame,
              ComboMatch.variant => l.effectVariant,
              ComboMatch.unrelated => l.effectMissing,
            };
            return WorkbenchCard(
              borderColor: selected.contains(id)
                  ? WorkbenchTokens.accent
                  : WorkbenchTokens.border,
              key: ValueKey('effect-row-$id'),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (r != null)
                          Checkbox(
                            value: selected.contains(id),
                            onChanged: (v) => refresh(() {
                              if (v != true) {
                                selected.remove(id);
                              } else {
                                if (selected.length == 2) selected.removeAt(0);
                                selected.add(id);
                              }
                            }),
                          ),
                        Expanded(
                          child: Text(
                            '$description · Seed ${old?.seed ?? r!.parameters.seed}',
                          ),
                        ),
                        if (old != null)
                          IconButton(
                            tooltip: l.effectRemove,
                            onPressed: () => refresh(() {
                              saved.remove(id);
                              if (r == null) ids.remove(id);
                            }),
                            icon: const Icon(Icons.remove_circle_outline),
                          ),
                        IconButton(
                          key: ValueKey('effect-star-$id'),
                          tooltip: l.effectPin,
                          onPressed: () => edit(pin: !star),
                          icon: Icon(star ? Icons.star : Icons.star_outline),
                        ),
                      ],
                    ),
                    if (r != null)
                      InkWell(
                        onTap: () => _hubZoom(ctx, r),
                        child: SizedBox(
                          height: 280,
                          child: _workbenchResultImage(ctx, r, cacheWidth: 820),
                        ),
                      )
                    else
                      const Icon(Icons.broken_image_outlined),
                    SelectableText(weights(recipe)),
                    Text(l.effectScene),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final (i, text) in scenes.indexed)
                          ChoiceChip(
                            label: Text(text),
                            selected: scene == i,
                            onSelected: (v) => edit(category: i, clear: !v),
                          ),
                      ],
                    ),
                    const Divider(),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final (i, text) in tags.indexed)
                          FilterChip(
                            label: Text(text),
                            selected: labels.contains(i),
                            onSelected: (v) {
                              final next = {...labels};
                              if (v) {
                                next.add(i);
                              } else {
                                next.remove(i);
                              }
                              edit(values: next);
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }

          return AlertDialog(
            title: Text('${l.effectTitle} · ${combo.name}'),
            content: SizedBox(
              width: 1100,
              height: 740,
              child: LayoutBuilder(
                builder: (context, box) {
                  final cols = box.maxWidth >= 840 ? 2 : 1;
                  return ListView.separated(
                    key: const ValueKey('combo-effect-rows'),
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemCount: (ids.length / cols).ceil() + 1,
                    itemBuilder: (_, i) => i > 0
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 12,
                            children: [
                              for (int j = 0; j < cols; j++)
                                Expanded(
                                  child: (i - 1) * cols + j < ids.length
                                      ? card(ids[(i - 1) * cols + j])
                                      : const SizedBox.shrink(),
                                ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(l.effectHint),
                              SelectableText(weights(combo.activeLoras)),
                              if (ids.isEmpty) Text(l.effectEmpty),
                              if (evidence.isNotEmpty) ...[
                                Text(
                                  l.effectEvidence,
                                  style: Theme.of(ctx).textTheme.titleSmall,
                                ),
                                for (final s in evidence) Text(s),
                              ],
                            ],
                          ),
                  );
                },
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: selected.length == 2
                    ? () => _labCompare(
                        history[selected.first]!,
                        history[selected.last]!,
                      )
                    : null,
                child: Text(
                  '${l.lyHubCompare} · A ↔ B  (${selected.length}/2)',
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(l.common_cancel),
              ),
              FilledButton(
                key: const ValueKey('effects-save'),
                onPressed: () => Navigator.pop(ctx, saved.values.toList()),
                child: Text(l.common_save),
              ),
            ],
          );
        },
      ),
    );
  }
}
