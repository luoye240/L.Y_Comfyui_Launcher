part of 'comfyui_workbench.dart';

extension _WorkbenchResult on ComfyUIWorkbenchState {
  Widget _resultView(BuildContext context) {
    if (_historyPair case final pair?) {
      return _historyComparison(context, pair);
    }
    final record =
        _gallery.where((item) => item.taskId == _selectedResultId).firstOrNull ??
        (_canvasRecord?.taskId == _selectedResultId ? _canvasRecord : null) ??
        _works.items
            .map((work) => work.record)
            .where((item) => item.taskId == _selectedResultId)
            .firstOrNull;
    final showLiveCanvas = _active && _viewingLiveTask;
    final preview = showLiveCanvas ? _livePreview : null;
    final l10n = context.l10n;
    final showDualCompare =
        !showLiveCanvas &&
        _pass1Record != null &&
        _pass2Record != null &&
        (_selectedResultId == _pass1Record!.taskId ||
            _selectedResultId == _pass2Record!.taskId);
    return ColoredBox(
      key: const ValueKey('workbench-result-surface'),
      color: _workbenchCanvasColor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: preview != null
                  ? _WorkbenchZoomableResult(
                      resetKey: _record?.taskId,
                      onSecondaryTapDown: (details) => unawaited(
                        showWorkbenchImageContextMenu(
                          context,
                          globalPosition: details.globalPosition,
                          memoryBytes: preview,
                          promptText:
                              _record?.parameters.effectivePositive ??
                              _effectivePositivePrompt(),
                          onSendToObfuscation: () => unawaited(
                            _sendToObfuscation(
                              memoryBytes: preview,
                              name: 'preview.png',
                            ),
                          ),
                          botSubmenu: _botSubmenuAction(
                            memoryBytes: preview,
                            promptText:
                                _record?.parameters.effectivePositive ??
                                _effectivePositivePrompt(),
                          ),
                        ),
                      ),
                      child: SizedBox.expand(
                        child: Image.memory(
                          preview,
                          key: const ValueKey('workbench-live-preview'),
                          semanticLabel: l10n.wbLivePreview,
                          gaplessPlayback: true,
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => _EmptyImages(
                            icon: Icons.hourglass_top_outlined,
                            label: l10n.wbRunning,
                          ),
                        ),
                      ),
                    )
                  : showLiveCanvas
                  ? _EmptyImages(
                      icon: Icons.hourglass_top_outlined,
                      label: _statusLabel(
                        l10n,
                        _record?.status ?? ComfyUIGenerationStatus.preparing,
                      ),
                    )
                  : showDualCompare
                  ? _DualPassCanvas(
                      pass1: _pass1Record!,
                      pass2: _pass2Record!,
                      selectedId: _selectedResultId,
                      mode: _dualCanvasMode,
                      splitRatio: _splitRatio,
                      splitLocked: _splitLocked,
                      onModeChanged: (mode) =>
                          _edit(() => _dualCanvasMode = mode),
                      onSplitChanged: (ratio) =>
                          _edit(() => _splitRatio = ratio),
                      onToggleLock: () =>
                          _edit(() => _splitLocked = !_splitLocked),
                      onSelectRecord: (selected) => _edit(() {
                        _selectedResultId = selected.taskId;
                        _canvasRecord = selected;
                        _dualCanvasMode = _DualCanvasMode.single;
                      }),
                      onSecondaryTapDownForRecord: (rec, details) => unawaited(
                        showWorkbenchImageContextMenu(
                          context,
                          globalPosition: details.globalPosition,
                          filePath: rec.outputPath,
                          comparison: _compareActions(rec),
                          promptText: rec.parameters.effectivePositive,
                          onSendToObfuscation: () => unawaited(
                            _sendToObfuscation(filePath: rec.outputPath),
                          ),
                          botSubmenu: _botSubmenuAction(
                            filePath: rec.outputPath,
                            promptText: rec.parameters.effectivePositive,
                          ),
                          onImportMetadata: _canRestoreWork(rec)
                              ? () => _restoreImage(rec)
                              : null,
                        ),
                      ),
                    )
                  : record != null
                  ? _WorkbenchZoomableResult(
                      resetKey: record.taskId,
                      onSecondaryTapDown: (details) => unawaited(
                        showWorkbenchImageContextMenu(
                          context,
                          globalPosition: details.globalPosition,
                          filePath: record.outputPath,
                          comparison: _compareActions(record),
                          promptText: record.parameters.effectivePositive,
                          onSendToObfuscation: () => unawaited(
                            _sendToObfuscation(filePath: record.outputPath),
                          ),
                          botSubmenu: _botSubmenuAction(
                            filePath: record.outputPath,
                            promptText: record.parameters.effectivePositive,
                          ),
                          onImportMetadata: _canRestoreWork(record)
                              ? () => _restoreImage(record)
                              : null,
                        ),
                      ),
                      child: _workbenchResultImage(
                        context,
                        record,
                        key: const ValueKey('workbench-result-image'),
                      ),
                    )
                  : const _WorkbenchEmptyBrand(),
                ),
                if (_active && !_viewingLiveTask)
                  Positioned(
                    top: 12,
                    left: 12,
                    child: Material(
                      color: WorkbenchTokens.card.withValues(alpha: .95),
                      borderRadius: BorderRadius.circular(999),
                      elevation: 2,
                      child: InkWell(
                        key: const ValueKey('workbench-canvas-return-live'),
                        borderRadius: BorderRadius.circular(999),
                        onTap: () => _edit(() => _viewingLiveTask = true),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: WorkbenchTokens.accent.withValues(
                                alpha: .35,
                              ),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 6,
                            children: [
                              const Icon(
                                Icons.play_circle_outline,
                                size: 15,
                                color: WorkbenchTokens.accent,
                              ),
                              Text(
                                '正在浏览历史成图 · 点击切回当前进行中任务',
                                style: UiText.sans(
                                  11.5,
                                  weight: FontWeight.w500,
                                  color: WorkbenchTokens.accent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                if (_active || _generationQueue.isNotEmpty)
                  Positioned(
                    top: 12,
                    right: 12,
                    child: _floatingQueueWidget(context),
                  ),
              ],
            ),
          ),
          _taskBar(context),
        ],
      ),
    );
  }

  Widget _floatingQueueWidget(BuildContext context) {
    final runningReq = _activeQueueRequest;
    final progress = _progress;
    final stepText = (progress != null && progress.totalSteps > 0)
        ? '${progress.currentStep} / ${progress.totalSteps}'
        : null;
    final fraction = (progress != null && progress.totalSteps > 0)
        ? (progress.currentStep / progress.totalSteps).clamp(0.0, 1.0)
        : null;
    final runningLabel = runningReq?.label ??
        (_record == null
            ? '正在生成'
            : _describeQueuedRequest(_record!.parameters, _pendingPass2?.params));
    final runningPrompt = runningReq?.summary ??
        _record?.parameters.effectivePositive.trim() ??
        '';
    return Container(
      key: const ValueKey('workbench-floating-queue'),
      width: 300,
      decoration: BoxDecoration(
        color: WorkbenchTokens.card.withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: WorkbenchTokens.border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x18111827),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            decoration: const BoxDecoration(
              color: WorkbenchTokens.card,
              border: Border(
                bottom: BorderSide(color: WorkbenchTokens.rowDivider),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: _active ? WorkbenchTokens.accent : WorkbenchTokens.faint,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  '生成队列',
                  style: UiText.sans(
                    12,
                    weight: FontWeight.w600,
                    color: WorkbenchTokens.ink,
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    '${_active ? 1 : 0} 生成中 · ${_generationQueue.length} 排队',
                    style: UiText.sans(
                      10.5,
                      weight: FontWeight.w600,
                      color: WorkbenchTokens.accent,
                    ),
                  ),
                ),
                const Spacer(),
                InkWell(
                  key: const ValueKey('workbench-queue-toggle'),
                  borderRadius: BorderRadius.circular(5),
                  onTap: () => _edit(
                    () => _queuePanelCollapsed = !_queuePanelCollapsed,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Text(
                      _queuePanelCollapsed ? '展开' : '收起',
                      style: UiText.sans(11, color: WorkbenchTokens.muted),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (!_queuePanelCollapsed)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: ListView(
                padding: const EdgeInsets.all(8),
                shrinkWrap: true,
                children: [
                  if (_active)
                    InkWell(
                      onTap: () => _edit(() => _viewingLiveTask = true),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFBFDBFE)),
                        ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 4,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  stepText != null
                                      ? (_pendingPass2 != null
                                            ? '● 一采生成中 · $stepText'
                                            : '● 正在生成 · $stepText')
                                      : '● 正在生成',
                                  style: UiText.sans(
                                    11,
                                    weight: FontWeight.w600,
                                    color: WorkbenchTokens.accent,
                                  ),
                                ),
                              ),
                              InkWell(
                                onTap: _cancelling ? null : _cancel,
                                child: Text(
                                  _cancelling ? '取消中' : '中止',
                                  style: UiText.sans(
                                    11,
                                    color: WorkbenchTokens.danger,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Text(
                            runningLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: UiText.sans(
                              12,
                              weight: FontWeight.w600,
                              color: WorkbenchTokens.ink,
                            ),
                          ),
                          if (runningPrompt.isNotEmpty)
                            Text(
                              runningPrompt,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: UiText.sans(
                                11,
                                color: WorkbenchTokens.muted,
                              ),
                            ),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: fraction,
                              minHeight: 3,
                              backgroundColor: const Color(0xFFDBEAFE),
                              color: WorkbenchTokens.accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                    ),
                  for (var i = 0; i < _generationQueue.length; i++)
                    Builder(
                      builder: (context) {
                        final item = _generationQueue[i];
                        return Container(
                          key: ValueKey('workbench-queue-item-${item.id}'),
                          margin: const EdgeInsets.only(top: 6),
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: WorkbenchTokens.card,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: WorkbenchTokens.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 3,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '排队中 · #${item.id}',
                                      style: UiText.sans(
                                        11,
                                        weight: FontWeight.w500,
                                        color: WorkbenchTokens.muted,
                                      ),
                                    ),
                                  ),
                                  InkWell(
                                    key: ValueKey(
                                      'workbench-queue-remove-${item.id}',
                                    ),
                                    onTap: () => _edit(
                                      () => _generationQueue.removeAt(i),
                                    ),
                                    child: Text(
                                      '移除',
                                      style: UiText.sans(
                                        11,
                                        color: WorkbenchTokens.danger,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                item.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: UiText.sans(
                                  12,
                                  weight: FontWeight.w500,
                                  color: WorkbenchTokens.ink,
                                ),
                              ),
                              if (item.summary.isNotEmpty)
                                Text(
                                  item.summary,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: UiText.sans(
                                    11,
                                    color: WorkbenchTokens.muted,
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _WorkbenchZoomableResult extends StatefulWidget {
  const _WorkbenchZoomableResult({
    required this.resetKey,
    required this.child,
    this.onSecondaryTapDown,
  });

  final Object? resetKey;
  final Widget child;
  final GestureTapDownCallback? onSecondaryTapDown;

  @override
  State<_WorkbenchZoomableResult> createState() =>
      _WorkbenchZoomableResultState();
}

class _WorkbenchZoomableResultState extends State<_WorkbenchZoomableResult> {
  final _controller = TransformationController();
  double _scale = 1.0;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_handleTransform);
  }

  @override
  void didUpdateWidget(covariant _WorkbenchZoomableResult oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.resetKey != oldWidget.resetKey) {
      _resetZoom();
    }
  }

  void _handleTransform() {
    final next = _controller.value.getMaxScaleOnAxis();
    if ((next - _scale).abs() > 0.01) {
      setState(() => _scale = next);
    }
  }

  void _resetZoom() {
    if (_controller.value != Matrix4.identity()) {
      _controller.value = Matrix4.identity();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_handleTransform);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final zoomed = _scale > 1.01;
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onDoubleTap: _resetZoom,
          onSecondaryTapDown: widget.onSecondaryTapDown,
          child: InteractiveViewer(
            key: const ValueKey('workbench-result-zoom'),
            transformationController: _controller,
            minScale: 1.0,
            maxScale: 8.0,
            boundaryMargin: const EdgeInsets.all(double.infinity),
            child: widget.child,
          ),
        ),
        if (zoomed)
          Positioned(
            top: 8,
            right: 8,
            child: Material(
              color: WorkbenchTokens.card.withValues(alpha: 0.94),
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(
                  WorkbenchTokens.controlRadius,
                ),
                side: const BorderSide(color: WorkbenchTokens.border),
              ),
              child: InkWell(
                key: const ValueKey('workbench-zoom-reset'),
                borderRadius: BorderRadius.circular(6),
                onTap: _resetZoom,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      const Icon(Icons.fit_screen_outlined, size: 15),
                      Text(
                        '${(_scale * 100).round()}%',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _WorkbenchEmptyBrand extends StatelessWidget {
  const _WorkbenchEmptyBrand();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final mark = Column(
      key: const ValueKey('workbench-empty-brand'),
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface,
            border: Border.all(color: colors.outlineVariant),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Icon(Icons.hub_outlined, size: 34, color: colors.primary),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          context.l10n.wbTitle,
          style: Theme.of(context).textTheme.headlineSmall,
          textAlign: TextAlign.center,
        ),
      ],
    );
    return IgnorePointer(
      child: Center(
        child: MediaQuery.disableAnimationsOf(context)
            ? mark
            : TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 800),
                curve: Curves.easeOutCubic,
                child: mark,
                builder: (_, value, child) => Opacity(
                  key: const ValueKey('workbench-brand-opacity'),
                  opacity: value,
                  child: Transform.translate(
                    offset: Offset(0, (1 - value) * 8),
                    child: child,
                  ),
                ),
              ),
      ),
    );
  }
}

String _resultTitle(ComfyUIGenerationRecord record) {
  final prompt = record.parameters.positive.trim();
  return prompt.isNotEmpty
      ? prompt
      : (record.parameters.importedWorkflow?.name ?? record.templateId);
}

Widget _workbenchResultImage(
  BuildContext context,
  ComfyUIGenerationRecord record, {
  Key? key,
  int? cacheWidth,
  bool knownMissing = false,
  BoxFit fit = BoxFit.contain,
  FilterQuality filterQuality = FilterQuality.medium,
  bool gaplessPlayback = false,
}) {
  Widget missing() => _EmptyImages(
    icon: Icons.broken_image_outlined,
    label: context.l10n.wbImageUnavailable,
  );
  final file = record.outputPath;
  return SizedBox.expand(
    key: key,
    child: file == null || knownMissing
        ? missing()
        : Image.file(
            File(file),
            fit: fit,
            cacheWidth: cacheWidth,
            filterQuality: filterQuality,
            gaplessPlayback: gaplessPlayback,
            errorBuilder: (_, _, _) => missing(),
          ),
  );
}

class _DualPassCanvas extends StatelessWidget {
  const _DualPassCanvas({
    required this.pass1,
    required this.pass2,
    required this.selectedId,
    required this.mode,
    required this.splitRatio,
    required this.splitLocked,
    required this.onModeChanged,
    required this.onSplitChanged,
    required this.onToggleLock,
    required this.onSelectRecord,
    required this.onSecondaryTapDownForRecord,
    this.history = false,
  });

  final bool history;
  final ComfyUIGenerationRecord pass1;
  final ComfyUIGenerationRecord pass2;
  final String? selectedId;
  final _DualCanvasMode mode;
  final double splitRatio;
  final bool splitLocked;
  final ValueChanged<_DualCanvasMode> onModeChanged;
  final ValueChanged<double> onSplitChanged;
  final VoidCallback onToggleLock;
  final ValueChanged<ComfyUIGenerationRecord> onSelectRecord;
  final void Function(ComfyUIGenerationRecord record, TapDownDetails details)
  onSecondaryTapDownForRecord;

  @override
  Widget build(BuildContext context) {
    final firstLabel = history ? 'A' : context.l10n.wbCompareFirst;
    final secondLabel = history ? 'B' : context.l10n.wbCompareSecond;
    final activeSingle = selectedId == pass1.taskId ? pass1 : pass2;
    Widget badge(String label) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: WorkbenchTokens.ink.withValues(alpha: .72),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: UiText.sans(11, weight: FontWeight.w500, color: Colors.white),
      ),
    );

    Widget thumb(String label, ComfyUIGenerationRecord rec) {
      final selected =
          mode == _DualCanvasMode.single && selectedId == rec.taskId;
      return InkWell(
        onTap: () => onSelectRecord(rec),
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: WorkbenchTokens.card,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: selected
                  ? WorkbenchTokens.accent
                  : WorkbenchTokens.border,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: SizedBox(
                  width: 32,
                  height: 32,
                  child: _workbenchResultImage(context, rec),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Text(
                  label,
                  style: UiText.sans(
                    11.5,
                    weight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: WorkbenchTokens.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      key: const ValueKey('workbench-dual-canvas'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: switch (mode) {
            _DualCanvasMode.single => _WorkbenchZoomableResult(
              resetKey: activeSingle.taskId,
              onSecondaryTapDown: (details) =>
                  onSecondaryTapDownForRecord(activeSingle, details),
              child: _workbenchResultImage(
                context,
                activeSingle,
                key: const ValueKey('workbench-result-image'),
              ),
            ),
            _DualCanvasMode.sideBySide => Row(
              spacing: 12,
              children: [
                Expanded(
                  child: WorkbenchCard(
                    padding: const EdgeInsets.all(8),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _WorkbenchZoomableResult(
                          resetKey: 'side-${pass1.taskId}',
                          onSecondaryTapDown: (details) =>
                              onSecondaryTapDownForRecord(pass1, details),
                          child: _workbenchResultImage(context, pass1),
                        ),
                        Positioned(top: 6, left: 6, child: badge(firstLabel)),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: WorkbenchCard(
                    padding: const EdgeInsets.all(8),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _WorkbenchZoomableResult(
                          resetKey: 'side-${pass2.taskId}',
                          onSecondaryTapDown: (details) =>
                              onSecondaryTapDownForRecord(pass2, details),
                          child: _workbenchResultImage(context, pass2),
                        ),
                        Positioned(top: 6, left: 6, child: badge(secondLabel)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            _DualCanvasMode.split => LayoutBuilder(
              builder: (context, constraints) {
                final w = constraints.maxWidth;
                void updateAt(double dx) {
                  if (w <= 0) return;
                  onSplitChanged((dx / w).clamp(0.02, 0.98));
                }

                return MouseRegion(
                  key: const ValueKey('workbench-dual-split-region'),
                  onHover: splitLocked
                      ? null
                      : (event) => updateAt(event.localPosition.dx),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (details) {
                      if (!splitLocked) updateAt(details.localPosition.dx);
                      onToggleLock();
                    },
                    onSecondaryTapDown: (details) => onSecondaryTapDownForRecord(
                        details.localPosition.dx < w * splitRatio ? pass1 : pass2, details),
                    onHorizontalDragUpdate: splitLocked
                        ? null
                        : (details) => updateAt(details.localPosition.dx),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _workbenchResultImage(context, pass2),
                        ClipRect(
                          clipper: _LeftFractionClipper(splitRatio),
                          child: _workbenchResultImage(context, pass1),
                        ),
                        Positioned(
                          left: (w * splitRatio - 1).clamp(0.0, w - 2),
                          top: 0,
                          bottom: 0,
                          width: 2,
                          child: const ColoredBox(color: Colors.white),
                        ),
                        Positioned(
                          left: (w * splitRatio - 12).clamp(0.0, w - 24),
                          top: constraints.maxHeight / 2 - 12,
                          width: 24,
                          height: 24,
                          child: Container(
                            decoration: BoxDecoration(
                              color: WorkbenchTokens.card,
                              shape: BoxShape.circle,
                              border: Border.all(color: WorkbenchTokens.border),
                            ),
                            child: const Icon(
                              Icons.compare_arrows,
                              size: 14,
                              color: WorkbenchTokens.ink,
                            ),
                          ),
                        ),
                        Positioned(top: 8, left: 8, child: badge(history ? firstLabel : '一采 (左)')),
                        Positioned(top: 8, right: 8, child: badge(history ? secondLabel : '二采 (右)')),
                      ],
                    ),
                  ),
                );
              },
            ),
          },
        ),
        if (!history) const SizedBox(height: 10),
        if (!history) WorkbenchCard(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            children: [
              thumb('一采', pass1),
              const SizedBox(width: 8),
              thumb('二采', pass2),
              const Spacer(),
              if (mode == _DualCanvasMode.split)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: OutlinedButton.icon(
                    onPressed: onToggleLock,
                    icon: Icon(
                      splitLocked ? Icons.lock : Icons.lock_open_outlined,
                      size: 14,
                    ),
                    label: Text(splitLocked ? '已锁定位置' : '跟随鼠标'),
                  ),
                ),
              UiSegmented<_DualCanvasMode>(
                values: _DualCanvasMode.values,
                selected: mode,
                labelOf: (m) => switch (m) {
                  _DualCanvasMode.split => '叠加对比',
                  _DualCanvasMode.sideBySide => '并排',
                  _DualCanvasMode.single => '单图',
                },
                onChanged: onModeChanged,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LeftFractionClipper extends CustomClipper<Rect> {
  const _LeftFractionClipper(this.fraction);
  final double fraction;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * fraction.clamp(0.0, 1.0), size.height);

  @override
  bool shouldReclip(_LeftFractionClipper oldClipper) =>
      oldClipper.fraction != fraction;
}
