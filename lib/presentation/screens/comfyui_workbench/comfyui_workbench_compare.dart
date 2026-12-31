part of 'comfyui_workbench.dart';

typedef _HistoryPair = ({ComfyUIGenerationRecord a, ComfyUIGenerationRecord b});

extension _HistoryComparisonActions on ComfyUIWorkbenchState {
  ComfyUIGenerationRecord? get _compareCurrent {
    if (_active && _viewingLiveTask) return null;
    if (_selectedResultId == null) return _historyPair?.b;
    return _historyPair?.b ??
        _gallery.where((r) => r.taskId == _selectedResultId).firstOrNull ??
        (_canvasRecord?.taskId == _selectedResultId ? _canvasRecord : null) ??
        _works.items
            .map((w) => w.record)
            .where((r) => r.taskId == _selectedResultId)
            .firstOrNull;
  }

  void _compareRecords(ComfyUIGenerationRecord a, ComfyUIGenerationRecord b) {
    if (a.taskId == b.taskId) return;
    _updateComparison(() {
      _historyPair = (a: a, b: b);
      _centerTab = 1;
      _viewingLiveTask = false;
      _clearPrimaryPages();
    });
  }

  WorkbenchCompareActions? _compareActions(
    ComfyUIGenerationRecord record, {
    VoidCallback? beforeOpen,
  }) {
    if (record.status != ComfyUIGenerationStatus.completed ||
        record.outputPath == null) {
      return null;
    }
    final pinned = _compareAnchor;
    final isPinned = pinned?.taskId == record.taskId;
    final grouped = _experiment.containsKey(record.taskId);
    final useBaseline = pinned != null && !isPinned;
    final current = _compareCurrent;
    void open(ComfyUIGenerationRecord a, ComfyUIGenerationRecord b) {
      beforeOpen?.call();
      _compareRecords(a, b);
    }

    return (
      pinned: isPinned,
      grouped: grouped,
      useBaseline: useBaseline,
      lab: () {
        beforeOpen?.call();
        unawaited(_openLab(record));
      },
      compare: useBaseline
          ? () => open(pinned, record)
          : current != null && current.taskId != record.taskId
          ? () => open(record, current)
          : null,
      togglePin: () =>
          _updateComparison(() => _compareAnchor = isPinned ? null : record),
      toggleGroup: () => _updateComparison(() {
        if (grouped) {
          _experiment.remove(record.taskId);
        } else {
          _experiment[record.taskId] = record;
        }
      }),
    );
  }

  Widget _comparisonShelf(BuildContext context) {
    final l = context.l10n;
    final pinned = _compareAnchor;
    final current = _compareCurrent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (pinned != null)
          Row(
            children: [
              const Icon(
                Icons.push_pin_outlined,
                size: 16,
                color: WorkbenchTokens.accent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'A · ${_shortImageName(pinned)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                tooltip: l.wbCompareWithA,
                icon: const Icon(Icons.compare, size: 17),
                onPressed: current == null || current.taskId == pinned.taskId
                    ? null
                    : () => _compareRecords(pinned, current),
              ),
              IconButton(
                tooltip: l.wbCompareUnpin,
                icon: const Icon(Icons.close, size: 16),
                onPressed: () => _updateComparison(() => _compareAnchor = null),
              ),
            ],
          ),
        if (_experiment.isNotEmpty) ...[
          Text(
            '${l.wbCompareExperiments} · ${_experiment.length}',
            style: UiText.sans(12, weight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 54,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _experiment.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, i) {
                final item = _experiment.values.elementAt(i);
                final base =
                    pinned ?? _historyPair?.a ?? _experiment.values.first;
                return Tooltip(
                  message: _shortImageName(item),
                  child: InkWell(
                    key: ValueKey('experiment-${item.taskId}'),
                    onTap: () => base.taskId == item.taskId
                        ? _openResult(item)
                        : _compareRecords(base, item),
                    onSecondaryTapDown: (d) => _comparisonMenu(item, d),
                    child: SizedBox.square(
                      dimension: 54,
                      child: _workbenchResultImage(
                        context,
                        item,
                        cacheWidth: 100,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  void _comparisonMenu(ComfyUIGenerationRecord record, TapDownDetails d) {
    unawaited(
      showWorkbenchImageContextMenu(
        context,
        globalPosition: d.globalPosition,
        filePath: record.outputPath,
        promptText: record.parameters.effectivePositive,
        comparison: _compareActions(record),
        onPlaceOnCanvas: () => _openResult(record),
        onImportMetadata: _canRestoreWork(record)
            ? () => _restoreImage(record)
            : null,
        onSendToObfuscation: () =>
            unawaited(_sendToObfuscation(filePath: record.outputPath)),
        botSubmenu: _botSubmenuAction(
          filePath: record.outputPath,
          promptText: record.parameters.effectivePositive,
        ),
      ),
    );
  }

  Widget _historyComparison(BuildContext context, _HistoryPair pair) {
    final history = [
      ..._sessionHistory,
      ..._gallery,
      ..._experiment.values,
      pair.a,
      pair.b,
    ];
    return Column(
      children: [
        Expanded(
          child: WorkbenchHistoryComparison(
            key: ValueKey((pair.a.taskId, pair.b.taskId)),
            a: ComparisonRun.resolve(pair.a, history),
            b: ComparisonRun.resolve(pair.b, history),
            fingerprints: _loraFingerprints,
            trialResults: _trialResults,
            onClose: () => _updateComparison(() => _historyPair = null),
            onSwap: () => _compareRecords(pair.b, pair.a),
            onMenu: _comparisonMenu,
            onTest: _testDifference,
          ),
        ),
        _taskBar(context),
      ],
    );
  }

  Future<void> _testDifference(
    WorkbenchComparison diff,
    ComparisonRow row,
  ) async {
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    void notice(String label) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(content: Text(label)));
    }

    final base = diff.a;
    final pair = _historyPair;
    final endpoint = _catalog?.url;
    if (!_hasConnection ||
        endpoint == null ||
        !WorkbenchComparison.canSubmitTo(base, endpoint) ||
        !_canRestoreWork(base)) {
      notice(l.wbCompareBlocked);
      return;
    }
    final ComfyUITextToImageParameters trial;
    try {
      trial = diff.trial(row);
      if (trial.referenceImages.values.any(
        (path) => path.isEmpty || !File(path).existsSync(),
      )) {
        notice(l.wbReferenceMissing);
        return;
      }
    } on Object {
      notice(l.wbCompareBlocked);
      return;
    }
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.wbCompareVerify),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.wbCompareConfirm),
                const SizedBox(height: 14),
                Text(
                  _rowTitle(l, row),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (row.detail.isNotEmpty) Text(row.detail),
                const SizedBox(height: 8),
                SelectableText(
                  'A   ${_compareValue(l, row.a)}\nB   ${_compareValue(l, row.b)}',
                ),
                const Divider(height: 24),
                Text(
                  '${l.generation_seed}   ${trial.seed}   ·   ${trial.width} × ${trial.height}',
                ),
                if (trial.referenceImages.isNotEmpty) ...[
                  Text(l.wbCompareReuse),
                  for (final ref in trial.referenceImages.entries)
                    Text('${ref.key} · ${p.basename(ref.value)}'),
                ],
                Text(endpoint, style: Theme.of(ctx).textTheme.bodySmall),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l.common_cancel),
          ),
          FilledButton(
            key: const ValueKey('compare-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l.wbGenerate),
          ),
        ],
      ),
    );
    if (!mounted || _shuttingDown || approved != true) return;
    if (!_hasConnection || _catalog?.url != endpoint) {
      notice(l.wbCompareBlocked);
      return;
    }
    final request = _QueuedGenerationRequest(
      id: _nextQueueSeq++,
      label: '${l.wbCompareVerify} · ${_rowTitle(l, row)}',
      summary: trial.effectivePositive.trim(),
      params: trial,
      presetId: base.presetId,
      presetVersion: base.presetVersion,
      trialBase: base,
      trialPair: pair,
    );
    if (_active) {
      _updateComparison(() => _generationQueue.add(request));
    } else {
      _startQueuedRequest(request);
    }
    notice(l.wbCompareQueued);
  }
}

String _shortImageName(ComfyUIGenerationRecord r) =>
    r.outputPath == null ? r.taskId : p.basename(r.outputPath!);

String _rowTitle(AppLocalizations l, ComparisonRow row) => switch (row.field) {
  'workflow' => l.wbTemplate,
  'seed' => l.generation_seed,
  'sampler' => l.generation_sampler,
  'scheduler' => l.wbScheduler,
  'steps' => l.wbSteps,
  'cfg' => l.wbCfg,
  'denoise' => l.wbCompareDenoise,
  'width' => l.wbWidth,
  'height' => l.wbHeight,
  'positive' => l.wbPositive,
  'negative' => l.wbNegative,
  'lora' => l.wbLora,
  'model_strength' => l.wbModelWeight,
  'clip_strength' => l.wbClipWeight,
  'input' => l.wbReferenceImages,
  'upstream' => l.wbCompareInput,
  'checkpoint' => l.wbCheckpoint,
  'vae' => l.wbVae,
  'text_encoder' => l.wbTextEncoder,
  'diffusion_model' => l.wbDiffusionModel,
  'image_review' => l.wbWorkflowImageReview,
  'roles' || 'append_roles' => l.wbRoleName,
  'rename' => l.wbCompareRename,
  'node' => l.wbLoraTarget,
  _ => row.field,
};

String _compareValue(AppLocalizations l, Object? v) => switch (v) {
  ComparisonValue.unknown => l.wbCompareUnknown,
  ComparisonValue.absent => l.wbCompareAbsent,
  ComparisonValue.enabled || true => l.common_enabled,
  ComparisonValue.disabled || false => l.common_disabled,
  ComparisonValue.snapshotA => 'A · ${l.wbCompareDifferent}',
  ComparisonValue.snapshotB => 'B · ${l.wbCompareDifferent}',
  null || '' => '—',
  _ => v.toString(),
};

class WorkbenchHistoryComparison extends StatefulWidget {
  const WorkbenchHistoryComparison({
    super.key,
    required this.a,
    required this.b,
    required this.fingerprints,
    required this.onClose,
    required this.onSwap,
    required this.onMenu,
    required this.onTest,
    this.trialResults = const {},
  });
  final ComparisonRun a, b;
  final Set<String> trialResults;
  final ComfyUILoraFingerprintIndex fingerprints;
  final VoidCallback onClose, onSwap;
  final void Function(ComfyUIGenerationRecord, TapDownDetails) onMenu;
  final void Function(WorkbenchComparison, ComparisonRow) onTest;
  @override
  State<WorkbenchHistoryComparison> createState() => _HistoryComparisonState();
}

class _HistoryComparisonState extends State<WorkbenchHistoryComparison> {
  _DualCanvasMode mode = _DualCanvasMode.sideBySide;
  bool only = true, expanded = true, locked = false, showA = true;
  double split = .5;
  int pass = 0;
  late WorkbenchComparison comparison;
  final opened = <ComparisonRow>{};

  bool get paired =>
      widget.a.first != null &&
      widget.b.first != null &&
      widget.a.second != null &&
      widget.b.second != null &&
      (widget.a.selected.firstPassTaskId == null) ==
          (widget.b.selected.firstPassTaskId == null);

  @override
  void initState() {
    super.initState();
    _load(
      paired
          ? widget.a.selected.firstPassTaskId == null
                ? 1
                : 2
          : 0,
    );
  }

  @override
  void didUpdateWidget(WorkbenchHistoryComparison oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.a.at(pass), comparison.a) ||
        !identical(widget.b.at(pass), comparison.b) ||
        oldWidget.fingerprints != widget.fingerprints) {
      _load(
        paired
            ? (pass == 0
                  ? (widget.a.selected.firstPassTaskId == null ? 1 : 2)
                  : pass)
            : 0,
      );
    }
  }

  void _load(int value) {
    pass = value;
    comparison = WorkbenchComparison(
      widget.a.at(pass)!,
      widget.b.at(pass)!,
      widget.fingerprints,
    );
    opened.clear();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final a = comparison.a, b = comparison.b;
    return ColoredBox(
      key: const ValueKey('workbench-history-compare'),
      color: WorkbenchTokens.canvas,
      child: LayoutBuilder(
        builder: (context, box) {
          final compact = box.maxWidth < 510;
          final height = expanded ? min(300.0, box.maxHeight * .43) : 42.0;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Material(
                color: WorkbenchTokens.card,
                child: SizedBox(
                  height: 44,
                  child: Row(
                    children: [
                      const SizedBox(width: 8),
                      if (!compact) ...[
                        Text(
                          l.wbCompareTitle,
                          style: UiText.sans(13, weight: FontWeight.w600),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final m in [
                                _DualCanvasMode.sideBySide,
                                _DualCanvasMode.split,
                                _DualCanvasMode.single,
                              ])
                                _modeButton(
                                  m,
                                  switch (m) {
                                    _DualCanvasMode.sideBySide =>
                                      l.wbCompareSide,
                                    _DualCanvasMode.split => l.wbCompareSplit,
                                    _DualCanvasMode.single => l.wbCompareSingle,
                                  },
                                  switch (m) {
                                    _DualCanvasMode.sideBySide =>
                                      Icons.view_column_outlined,
                                    _DualCanvasMode.split => Icons.compare,
                                    _DualCanvasMode.single => Icons.crop_square,
                                  },
                                  compact,
                                ),
                              if (mode == _DualCanvasMode.split)
                                IconButton(
                                  iconSize: 16,
                                  tooltip: locked
                                      ? l.wbCompareUnlock
                                      : l.wbCompareLock,
                                  icon: Icon(
                                    locked ? Icons.lock : Icons.lock_open,
                                  ),
                                  onPressed: () =>
                                      setState(() => locked = !locked),
                                ),
                              if (mode == _DualCanvasMode.single)
                                TextButton(
                                  onPressed: () =>
                                      setState(() => showA = !showA),
                                  child: Text(showA ? 'A → B' : 'B → A'),
                                ),
                              if (paired) ...[
                                const SizedBox(width: 8),
                                for (final n in [1, 2])
                                  TextButton(
                                    key: ValueKey('compare-pass-$n'),
                                    style: TextButton.styleFrom(
                                      minimumSize: const Size(40, 32),
                                      backgroundColor: n == pass
                                          ? WorkbenchTokens.controlBg
                                          : null,
                                      foregroundColor: n == pass
                                          ? WorkbenchTokens.accent
                                          : WorkbenchTokens.muted,
                                    ),
                                    onPressed: () => setState(() => _load(n)),
                                    child: Text(
                                      n == 1
                                          ? l.wbCompareFirst
                                          : l.wbCompareSecond,
                                    ),
                                  ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: l.wbCompareSwap,
                        iconSize: 18,
                        onPressed: widget.onSwap,
                        icon: const Icon(Icons.swap_horiz),
                      ),
                      IconButton(
                        key: const ValueKey('compare-close'),
                        tooltip: l.common_close,
                        iconSize: 18,
                        onPressed: widget.onClose,
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: _DualPassCanvas(
                    history: true,
                    pass1: a,
                    pass2: b,
                    selectedId: showA ? a.taskId : b.taskId,
                    mode: mode,
                    splitRatio: split,
                    splitLocked: locked,
                    onModeChanged: (m) => setState(() => mode = m),
                    onSplitChanged: (v) => setState(() => split = v),
                    onToggleLock: () => setState(() => locked = !locked),
                    onSelectRecord: (r) => setState(() => showA = r == a),
                    onSecondaryTapDownForRecord: widget.onMenu,
                  ),
                ),
              ),
              SizedBox(height: height, child: _panel(l, compact)),
            ],
          );
        },
      ),
    );
  }

  Widget _modeButton(
    _DualCanvasMode m,
    String label,
    IconData icon,
    bool compact,
  ) {
    return Tooltip(
      message: label,
      child: TextButton(
        key: ValueKey('compare-mode-${m.name}'),
        onPressed: () => setState(() => mode = m),
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minimumSize: const Size(34, 32),
          foregroundColor: mode == m
              ? WorkbenchTokens.accent
              : WorkbenchTokens.muted,
          backgroundColor: mode == m
              ? WorkbenchTokens.accent.withValues(alpha: .09)
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17),
            if (!compact) ...[
              const SizedBox(width: 5),
              Text(label, style: const TextStyle(fontSize: 12)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _panel(AppLocalizations l, bool compact) {
    final rows = comparison.rows.where((r) => !only || r.changed).toList();
    final note = [
      if (comparison.partial) l.wbComparePartial,
      if (comparison.differentInput)
        comparison.a.firstPassTaskId != null &&
                comparison.b.firstPassTaskId != null
            ? l.wbCompareInputDiff
            : l.wbReferenceImages,
      if (comparison.changes > 1) l.wbCompareCaution,
    ].join(' · ');
    final message = note.isEmpty ? l.wbCompareSameSource : note;
    String titleFor(ComfyUIGenerationRecord r) =>
        widget.trialResults.contains(r.taskId)
        ? '${l.wbCompareTestResult} · ${_shortImageName(r)}'
        : _shortImageName(r);
    Widget heading(String label) => Tooltip(
      message: label,
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: UiText.sans(12, weight: FontWeight.w600),
      ),
    );
    return Material(
      color: WorkbenchTokens.card,
      child: Column(
        children: [
          SizedBox(
            height: 40,
            child: Row(
              children: [
                IconButton(
                  key: const ValueKey('compare-expand'),
                  tooltip: expanded ? l.wbCompareHide : l.wbCompareShow,
                  onPressed: () => setState(() => expanded = !expanded),
                  icon: Icon(
                    expanded ? Icons.expand_more : Icons.expand_less,
                    size: 19,
                  ),
                ),
                if (!compact) ...[
                  heading('${l.blocks_miniParams} · ${comparison.changes}'),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Tooltip(
                    message: message,
                    child: Text(
                      message,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: UiText.sans(
                        12,
                        color: note.isEmpty
                            ? WorkbenchTokens.muted
                            : WorkbenchTokens.danger,
                      ),
                    ),
                  ),
                ),
                TextButton.icon(
                  key: const ValueKey('compare-only'),
                  onPressed: () => setState(() => only = !only),
                  icon: Icon(
                    only ? Icons.check_box : Icons.check_box_outline_blank,
                    size: 16,
                  ),
                  label: Text(
                    l.wbCompareOnly,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          if (expanded) ...[
            Container(
              height: 28,
              color: WorkbenchTokens.controlBg,
              padding: const EdgeInsets.only(left: 10),
              child: Row(
                children: [
                  Expanded(child: heading(l.blocks_miniParams)),
                  Expanded(child: heading('A · ${titleFor(comparison.a)}')),
                  Expanded(child: heading('B · ${titleFor(comparison.b)}')),
                  const SizedBox(width: 42),
                ],
              ),
            ),
            Expanded(
              child: rows.isEmpty
                  ? Center(child: Text(l.wbCompareEmpty))
                  : ListView.builder(
                      key: const ValueKey('compare-diff'),
                      itemCount: rows.length,
                      itemBuilder: (_, i) => _row(l, rows[i]),
                    ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _row(AppLocalizations l, ComparisonRow row) {
    final full = opened.contains(row);
    final title = _rowTitle(l, row);
    final prompt = row.field == 'positive' || row.field == 'negative';
    final av = _compareValue(l, row.a), bv = _compareValue(l, row.b);
    Widget value(String text, String other, Color color) {
      final highlight = prompt && row.changed && !row.unknown;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.only(right: 6),
          child: Text.rich(
            highlight ? _highlight(text, other, color) : TextSpan(text: text),
            maxLines: full ? null : 2,
            overflow: full ? TextOverflow.visible : TextOverflow.ellipsis,
            style: UiText.sans(
              12,
              color: row.unknown
                  ? WorkbenchTokens.muted
                  : row.changed && !highlight
                  ? color
                  : WorkbenchTokens.ink,
            ),
          ),
        ),
      );
    }

    return InkWell(
      onTap: () => setState(() {
        if (!opened.remove(row)) opened.add(row);
      }),
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.only(left: 10, top: 4, bottom: 4),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: WorkbenchTokens.rowDivider)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: UiText.sans(12, weight: FontWeight.w600),
                    ),
                    if (row.detail.isNotEmpty)
                      Text(
                        row.detail,
                        maxLines: full ? null : 2,
                        overflow: full
                            ? TextOverflow.visible
                            : TextOverflow.ellipsis,
                        style: UiText.sans(11, color: WorkbenchTokens.muted),
                      ),
                  ],
                ),
              ),
            ),
            value(av, bv, WorkbenchTokens.danger),
            value(bv, av, WorkbenchTokens.accent),
            SizedBox(
              width: 42,
              child: row.testable && !comparison.partial
                  ? IconButton(
                      key: ValueKey('verify-${row.field}-${row.detail}'),
                      tooltip: l.wbCompareVerify,
                      icon: const Icon(
                        Icons.science_outlined,
                        size: 17,
                        color: WorkbenchTokens.accent,
                      ),
                      onPressed: () => widget.onTest(comparison, row),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  // Keep punctuation and whitespace intact. Count repeated tags separately.
  TextSpan _highlight(String value, String other, Color color) {
    final pattern = RegExp(r'[\w]+|\s+|[^\s\w]', unicode: true);
    final counts = <String, int>{};
    for (final match in pattern.allMatches(other)) {
      final token = match[0]!;
      counts[token] = (counts[token] ?? 0) + 1;
    }
    final runs = <TextSpan>[];
    for (final match in pattern.allMatches(value)) {
      final token = match[0]!;
      final n = counts[token] ?? 0;
      if (n > 0) counts[token] = n - 1;
      runs.add(
        TextSpan(
          text: token,
          style: n > 0
              ? null
              : TextStyle(
                  color: color,
                  backgroundColor: color.withValues(alpha: .09),
                  fontWeight: FontWeight.w600,
                ),
        ),
      );
    }
    return TextSpan(children: runs);
  }
}
