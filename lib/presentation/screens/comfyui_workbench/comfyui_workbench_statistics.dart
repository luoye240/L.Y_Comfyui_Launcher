part of 'comfyui_workbench.dart';

class _WorkbenchStatistics extends StatefulWidget {
  const _WorkbenchStatistics({
    required this.works,
    required this.favorites,
    required this.loading,
    required this.onOpenGallery,
  });

  final ComfyUIWorks works;
  final Set<String> favorites;
  final bool loading;
  final ValueChanged<ComfyUIWorkFilter> onOpenGallery;

  @override
  State<_WorkbenchStatistics> createState() => _WorkbenchStatisticsState();
}

enum _ProductionInterval { day, week, month }

class _WorkbenchStatisticsState extends State<_WorkbenchStatistics> {
  _ProductionInterval _interval = _ProductionInterval.month;
  late ComfyUIWorkStatistics _stats = _calculate();

  ComfyUIWorkStatistics _calculate() =>
      ComfyUIWorkStatistics(widget.works, widget.favorites, DateTime.now());

  @override
  void didUpdateWidget(covariant _WorkbenchStatistics oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.works != oldWidget.works ||
        widget.favorites != oldWidget.favorites) {
      _stats = _calculate();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      key: const ValueKey('workbench-statistics-page'),
      color: _workbenchCanvasColor,
      child: StatsPageFrame(
        builder: (layout) => [
          WorkbenchPageHeader(
            eyebrow: 'Create / Statistics',
            title: l10n.navShell_page_statistics,
            padding: EdgeInsets.zero,
          ),
          _summary(layout),
          if (_stats.total == 0)
            UiCard(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 38),
                child: Center(child: Text(l10n.stats_emptyTitle)),
              ),
            )
          else ...[
            StatsCalendarCard.fromActivity(
              layout: layout,
              today: _stats.today,
              daily: _stats.days,
              onOpenDay: (day) => widget.onOpenGallery(
                ComfyUIWorkFilter(
                  start: day,
                  end: ComfyUIWorkStatistics.adjacentDay(day, 1),
                ),
              ),
            ),
            _production(layout),
            StatsCardGrid(
              columns: layout.columns,
              children: [
                UiCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      UiCardHeader(title: l10n.wbWorkSource),
                      for (final source in ComfyUIGenerationSource.values)
                        _bar(
                          'source-${source.name}',
                          _workSourceLabel(l10n, source),
                          _stats.sources[source] ?? 0,
                          _stats.total,
                          colors.primary,
                          onTap: () => widget.onOpenGallery(
                            ComfyUIWorkFilter(source: source),
                          ),
                        ),
                    ],
                  ),
                ),
                _resolutions(),
                _parameters(),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _summary(StatsLayout layout) {
    final l10n = context.l10n;
    final texts = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final avg = _stats.days.isEmpty
        ? '0'
        : StatsFormat.trim(_stats.total / _stats.days.length);
    final metrics = [
      (
        'works',
        Icons.photo_outlined,
        l10n.stats_kpiImages,
        StatsFormat.count(_stats.total),
        l10n.stats_kpiActiveDays(StatsFormat.count(_stats.days.length), avg),
        const ComfyUIWorkFilter(),
      ),
      (
        'favorites',
        Icons.star_border,
        l10n.stats_kpiFavorites,
        StatsFormat.count(_stats.favorites),
        l10n.stats_kpiFavoriteRate(
          StatsFormat.percent(_stats.favorites, _stats.total),
        ),
        const ComfyUIWorkFilter(favorites: true),
      ),
      (
        'streak',
        Icons.local_fire_department_outlined,
        l10n.stats_kpiStreak,
        StatsFormat.count(_stats.streak),
        l10n.stats_unitDays,
        null,
      ),
      (
        'storage',
        Icons.storage_outlined,
        l10n.stats_kpiStorage,
        widget.loading
            ? '—'
            : _stats.bytes < 1024
            ? '${StatsFormat.count(_stats.bytes)} B'
            : _stats.bytes < 1024 * 1024
            ? '${StatsFormat.trim(_stats.bytes / 1024)} KB'
            : StatsFormat.bytesText(_stats.bytes),
        widget.loading
            ? ''
            : l10n.wbMissingWorkFiles(StatsFormat.count(_stats.missingFiles)),
        null,
      ),
    ];
    return UiCard(
      padding: EdgeInsets.zero,
      child: LayoutBuilder(
        builder: (context, size) {
          final columns = size.maxWidth >= 650 ? 4 : 2;
          final width = (size.maxWidth - 2) / columns;
          return Wrap(
            children: [
              for (final (index, (id, icon, label, value, detail, filter))
                  in metrics.indexed)
                SizedBox(
                  width: width,
                  child: InkWell(
                    onTap: filter == null
                        ? null
                        : () => widget.onOpenGallery(filter),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 102),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        border: Border(
                          right: BorderSide(
                            color: (index + 1) % columns == 0
                                ? Colors.transparent
                                : colors.outlineVariant,
                          ),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                icon,
                                size: 15,
                                color: colors.onSurfaceVariant,
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Text(
                                  label,
                                  style: texts.labelMedium,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),
                          Text(
                            value,
                            key: ValueKey('workbench-stats-$id'),
                            style: texts.headlineSmall,
                          ),
                          Text(
                            detail,
                            style: texts.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  List<MapEntry<T, int>> _ranked<T>(Map<T, int> counts) =>
      counts.entries.toList()..sort((a, b) {
        final order = b.value.compareTo(a.value);
        return order == 0
            ? a.key.toString().compareTo(b.key.toString())
            : order;
      });

  Widget _production(StatsLayout layout) {
    final l10n = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final dates = MaterialLocalizations.of(context);
    String modelKey(String model) {
      final family = ComfyUIModelFamily.of(model);
      return family.label.isEmpty ? model : family.label;
    }

    final totals = <String, int>{};
    for (final entry in _stats.models.entries) {
      totals.update(
        modelKey(entry.key),
        (count) => count + entry.value,
        ifAbsent: () => entry.value,
      );
    }
    final models = _ranked(totals);
    final palette = [
      colors.primary,
      const Color(0xff5894d9),
      const Color(0xff6353ae),
      const Color(0xff138477),
      const Color(0xffae6429),
      const Color(0xffac4577),
    ];
    final modelColors = {
      for (final (i, entry)
          in models.where((entry) => entry.key.isNotEmpty).indexed)
        entry.key: palette[i % palette.length],
      '': colors.outline,
    };
    final periods = <DateTime, Map<String, int>>{};
    final activeDays = _stats.dailyModels.keys.toList()..sort();
    for (final day in activeDays) {
      final start = switch (_interval) {
        _ProductionInterval.day => day,
        _ProductionInterval.week => ComfyUIWorkStatistics.adjacentDay(
          day,
          1 - day.weekday,
        ),
        _ProductionInterval.month => DateTime(day.year, day.month),
      };
      final period = periods.putIfAbsent(start, () => {});
      for (final entry in _stats.dailyModels[day]!.entries) {
        period.update(
          modelKey(entry.key),
          (count) => count + entry.value,
          ifAbsent: () => entry.value,
        );
      }
    }
    int total(Map<String, int> period) =>
        period.values.fold(0, (sum, count) => sum + count);
    final high = periods.values.map(total).fold(1, max);
    final bars = periods.entries.toList();
    final chart = LayoutBuilder(
      builder: (context, bounds) {
        final barWidth = max(56.0, min(88.0, bounds.maxWidth / bars.length));
        return SizedBox(
          height: 171,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            reverse: true,
            itemCount: bars.length,
            itemBuilder: (context, index) {
              final entry = bars[bars.length - 1 - index];
              final start = entry.key;
              final periodTotal = total(entry.value);
              final end = switch (_interval) {
                _ProductionInterval.day => ComfyUIWorkStatistics.adjacentDay(
                  start,
                  1,
                ),
                _ProductionInterval.week => ComfyUIWorkStatistics.adjacentDay(
                  start,
                  7,
                ),
                _ProductionInterval.month => DateTime(
                  start.year,
                  start.month + 1,
                ),
              };
              final label = _interval == _ProductionInterval.month
                  ? dates.formatMonthYear(start)
                  : dates.formatCompactDate(start);
              return Tooltip(
                message:
                    '$label · ${l10n.stats_imagesCount(StatsFormat.count(periodTotal))}',
                child: InkWell(
                  onTap: () => widget.onOpenGallery(
                    ComfyUIWorkFilter(start: start, end: end),
                  ),
                  child: SizedBox(
                    width: barWidth,
                    child: Column(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '$periodTotal',
                                  style: Theme.of(context).textTheme.labelSmall,
                                ),
                                for (final model in models.reversed)
                                  if (entry.value[model.key] case final count?)
                                    ColoredBox(
                                      color: modelColors[model.key]!,
                                      child: SizedBox(
                                        width: min(36, barWidth * .52),
                                        height: 116 * count / high,
                                      ),
                                    ),
                              ],
                            ),
                          ),
                        ),
                        const Divider(height: 1),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 5, 4, 0),
                          child: Text(
                            label,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
    final ranking = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        UiSectionLabel(l10n.stats_productionModelsHint),
        for (final entry in models)
          _bar(
            'model-${entry.key}',
            _workModelLabel(l10n, entry.key),
            entry.value,
            _stats.total,
            modelColors[entry.key]!,
            onTap: () {
              final family = ComfyUIModelFamily.values
                  .where(
                    (family) =>
                        family.label.isNotEmpty && family.label == entry.key,
                  )
                  .firstOrNull;
              widget.onOpenGallery(
                family == null
                    ? ComfyUIWorkFilter(model: entry.key)
                    : ComfyUIWorkFilter(family: family),
              );
            },
          ),
      ],
    );
    String intervalLabel(_ProductionInterval value) => switch (value) {
      _ProductionInterval.day => l10n.stats_granularityDay,
      _ProductionInterval.week => l10n.stats_granularityWeek,
      _ProductionInterval.month => l10n.stats_granularityMonth,
    };
    return UiCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          UiCardHeader(
            title: l10n.stats_productionTitle,
            trailing: [
              UiSegmented<_ProductionInterval>(
                values: _ProductionInterval.values,
                selected: _interval,
                labelOf: intervalLabel,
                onChanged: (value) => setState(() => _interval = value),
              ),
            ],
          ),
          if (layout.wide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: chart),
                const SizedBox(width: 22),
                Expanded(flex: 2, child: ranking),
              ],
            )
          else ...[
            chart,
            const SizedBox(height: 13),
            ranking,
          ],
        ],
      ),
    );
  }

  Widget _resolutions() {
    final l10n = context.l10n;
    final color = Theme.of(context).colorScheme.primary;
    final sizes = _ranked(_stats.resolutions);
    final coverage = sizes.fold(0, (sum, entry) => sum + entry.value);
    return UiCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          UiCardHeader(
            title: l10n.stats_aspectTitle,
            subtitle: l10n.stats_imagesCount(StatsFormat.count(coverage)),
          ),
          if (sizes.isEmpty) const Text('—'),
          for (final entry in sizes)
            _bar(
              'size-${entry.key.width}x${entry.key.height}',
              _workResolutionLabel(entry.key),
              entry.value,
              coverage,
              color,
              onTap: widget.loading
                  ? null
                  : () => widget.onOpenGallery(
                      ComfyUIWorkFilter(resolution: entry.key),
                    ),
            ),
        ],
      ),
    );
  }

  Widget _parameters() {
    final l10n = context.l10n;
    final color = Theme.of(context).colorScheme.primary;
    List<Widget> rows<T>(
      String id,
      String label,
      Map<T, int> values,
      String Function(T) describe,
    ) {
      final coverage = values.values.fold(0, (sum, count) => sum + count);
      return [
        UiSectionLabel(
          '$label · ${l10n.stats_imagesCount(StatsFormat.count(coverage))}',
        ),
        for (final entry in _ranked(values).take(3))
          _bar(
            '$id-${entry.key}',
            describe(entry.key),
            entry.value,
            coverage,
            color,
          ),
        const SizedBox(height: 6),
      ];
    }

    return UiCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          UiCardHeader(title: l10n.stats_paramsTitle),
          ...rows(
            'sampler',
            l10n.generation_sampler,
            _stats.samplers,
            StatsFormat.sampler,
          ),
          ...rows('steps', l10n.wbSteps, _stats.steps, StatsFormat.count),
          ...rows('cfg', l10n.wbCfg, _stats.cfg, StatsFormat.trim),
          ...rows(
            'scheduler',
            l10n.wbScheduler,
            _stats.schedulers,
            (value) => value,
          ),
        ],
      ),
    );
  }

  Widget _bar(
    String id,
    String label,
    int count,
    int total,
    Color color, {
    VoidCallback? onTap,
  }) => StatsBarRow(
    key: ValueKey('workbench-stats-$id'),
    name: label,
    value: '${StatsFormat.count(count)} · ${StatsFormat.percent(count, total)}',
    color: color,
    dot: color,
    fraction: total == 0 ? 0 : count / total,
    onTap: onTap,
  );
}
