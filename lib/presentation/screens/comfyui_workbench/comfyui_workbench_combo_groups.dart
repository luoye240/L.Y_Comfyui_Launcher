part of 'comfyui_workbench.dart';

const _comboColors = [
  Color(0xff7651bb),
  Color(0xff12806b),
  Color(0xffaa661d),
  Color(0xff3273bf),
  Color(0xffae4e78),
];

/// Each run stays in execution order. Moving a row never silently reorders a workflow.
Iterable<Widget> _groupRows(
  BuildContext context,
  Iterable<(int, _WorkbenchLoraDraft)> entries,
  Widget Function(int, _WorkbenchLoraDraft) row,
) sync* {
  final values = entries.toList();
  for (int i = 0; i < values.length;) {
    final (index, item) = values[i++];
    final stamp = item.group;
    if (stamp == null) {
      yield row(index, item);
      continue;
    }
    final members = [item];
    final rows = [row(index, item)];
    while (i < values.length &&
        values[i].$2.group?.id == stamp.id &&
        values[i].$2.workflowNode == item.workflowNode) {
      final (k, next) = values[i++];
      members.add(next);
      rows.add(row(k, next));
    }
    final accent = _comboColors[stamp.color % _comboColors.length];
    final paused = stamp.resume != null;
    final l = context.l10n;
    final changed =
        stamp.count != members.length ||
        members.any(
          (v) =>
              double.tryParse(v.modelWeight.text) != v.group!.model ||
              double.tryParse(v.clipWeight.text) != v.group!.clip ||
              !(v.group!.resume ?? v.active),
        );
    final owner =
        context.findAncestorStateOfType<ComfyUIWorkbenchState>() ??
        (context is StatefulElement && context.state is ComfyUIWorkbenchState
            ? context.state as ComfyUIWorkbenchState
            : null);
    yield Container(
      key: ValueKey('combo-run-${stamp.id}-$index'),
      margin: const EdgeInsets.only(bottom: 8, top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: accent.withValues(alpha: .42)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(Icons.layers_outlined, size: 16, color: accent),
              const SizedBox(width: 5),
              Expanded(
                child: Tooltip(
                  message: stamp.name,
                  child: Text(
                    stamp.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: accent,
                    ),
                  ),
                ),
              ),
              if (changed)
                Text(
                  l.lyAdjusted,
                  style: TextStyle(fontSize: 11, color: accent),
                ),
              for (final item in [
                (
                  paused ? Icons.play_arrow_outlined : Icons.pause,
                  paused ? l.wbLoraEnable : l.wbLoraDisable,
                  'toggle',
                ),
                (Icons.link_off, l.lySeparate, 'split'),
                (Icons.close, l.common_delete, 'remove'),
              ])
                IconButton(
                  key: ValueKey('combo-${item.$3}-$index'),
                  tooltip: item.$2,
                  icon: Icon(item.$1, size: 16, color: accent),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 28,
                  ),
                  onPressed: owner == null
                      ? null
                      : () => owner._changeGroup(members, item.$3),
                ),
            ],
          ),
          AbsorbPointer(
            absorbing: paused,
            child: Opacity(
              opacity: paused ? 0.55 : 1,
              child: Column(children: rows),
            ),
          ),
        ],
      ),
    );
  }
}

extension _ComboActions on ComfyUIWorkbenchState {
  Future<void> _changeGroup(
    List<_WorkbenchLoraDraft> members,
    String action,
  ) async {
    final l = context.l10n;
    if (action == 'remove') {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(members.first.group!.name),
          content: Text(l.lyGroupRemove),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l.common_cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l.common_confirm),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
    }
    if (!members.every((m) => _loras.contains(m) && m.group != null)) return;
    _edit(() {
      for (final draft in members) {
        final stamp = draft.group!;
        if (action == 'remove') {
          _loras.remove(draft);
        } else if (action == 'split') {
          draft.group = null;
        } else {
          final resume = stamp.resume;
          draft.group = stamp.paused(resume == null ? draft.active : null);
          draft.active = resume ?? false;
        }
      }
    });
    for (final draft in members) {
      if (action == 'remove') _disposeLora(draft);
      if (action != 'split') {
        unawaited(
          _syncLoraTriggerWords(
            draft.name,
            active: _isLoraCurrentlyActive(draft.name),
          ),
        );
      }
    }
  }
}
