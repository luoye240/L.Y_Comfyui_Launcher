part of 'comfyui_workbench.dart';

Future<void> _hubZoom(
  BuildContext context,
  ComfyUIGenerationRecord record,
) async {
  await showDialog<void>(
    context: context,
    builder: (d) => Dialog(
      clipBehavior: Clip.antiAlias,
      backgroundColor: WorkbenchTokens.ink,
      child: Stack(
        fit: StackFit.expand,
        children: [
          InteractiveViewer(
            maxScale: 6,
            child: _workbenchResultImage(d, record, cacheWidth: 2400),
          ),
          Positioned(
            top: 10,
            right: 10,
            child: IconButton.filled(
              onPressed: () => Navigator.pop(d),
              icon: const Icon(Icons.close),
            ),
          ),
        ],
      ),
    ),
  );
}

extension _LabActions on ComfyUIWorkbenchState {
  Future<void> _labCompare(
    ComfyUIGenerationRecord a,
    ComfyUIGenerationRecord b,
  ) async {
    final history = [..._gallery, ..._experiment.values, a, b];
    await showDialog<void>(
      context: context,
      builder: (dialog) => Dialog(
        child: StatefulBuilder(
          builder: (ctx, refresh) => WorkbenchHistoryComparison(
            key: ValueKey((a.taskId, b.taskId)),
            a: ComparisonRun.resolve(a, history),
            b: ComparisonRun.resolve(b, history),
            fingerprints: _loraFingerprints,
            onClose: () => Navigator.pop(ctx),
            onSwap: () => refresh(() {
              final t = a;
              a = b;
              b = t;
            }),
            onMenu: _comparisonMenu,
            onTest: _testDifference,
          ),
        ),
      ),
    );
  }

  Future<void> _reviewLab(Map row) async {
    final all = {
      for (final r in [
        ..._gallery,
        ..._experiment.values,
        ..._works.items.map((w) => w.record),
      ])
        r.taskId: r,
    };
    final ids = row['tasks'] as List;
    final captions = row['labels'] as List? ?? [];
    final a = all[ids.firstOrNull];
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(d.l10n.labTitle),
        content: SizedBox(
          width: 850,
          child: SingleChildScrollView(
            child: Column(
              children: [
                SelectableText(row['text'].toString()),
                Wrap(
                  spacing: 10,
                  runSpacing: 12,
                  children: [
                    for (final (i, id) in ids.indexed)
                      SizedBox(
                        width: 240,
                        child: Column(
                          children: [
                            Text(
                              i < captions.length
                                  ? captions[i].toString()
                                  : '$i',
                            ),
                            if (all[id] case final r?)
                              InkWell(
                                onTap: i == 0 || a == null
                                    ? null
                                    : () => _labCompare(a, r),
                                child: SizedBox(
                                  height: 180,
                                  child: _workbenchResultImage(
                                    d,
                                    r,
                                    cacheWidth: 480,
                                  ),
                                ),
                              )
                            else
                              const Icon(Icons.broken_image_outlined),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d),
            child: Text(d.l10n.common_close),
          ),
        ],
      ),
    );
  }

  Future<void> _openLab(ComfyUIGenerationRecord? base, {String? focus}) async {
    final l = context.l10n;
    if (base == null ||
        base.outputPath == null ||
        base.status != ComfyUIGenerationStatus.completed) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l.labError)));
      return;
    }
    final diff = WorkbenchComparison(base, base, _loraFingerprints);
    final slots = diff.labSlots;
    if (slots.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l.labError)));
      return;
    }
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final start = focus == null
        ? 0
        : slots.indexWhere(
            (s) =>
                comfyUIWorkflowLoraIdentity(s.lora.name) ==
                comfyUIWorkflowLoraIdentity(focus),
          );
    if (start < 0) return;
    var target = start,
        weights = '0.25, 0.5, 0.75, 1',
        link = true,
        ablate = false;
    var running = false,
        stop = false,
        busy = false,
        message = '',
        summary = '',
        notes = '';
    ComfyUIGenerationTask? current;
    final records = [base];
    final labels = ['A'];
    final ratings = [<String>{}];
    final locale = Localizations.localeOf(context).toLanguageTag();
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) => StatefulBuilder(
        builder: (ctx, refresh) {
          final locked = running || busy || records.length > 1;
          final plan = () {
            try {
              return diff.labPlan(
                target: ablate ? null : target,
                weights: weights,
                link: link,
              );
            } catch (_) {
              return null;
            }
          }();
          String caption(int i, double? d) => d == null
              ? 'L${i + 1} · ${l.labOff}'
              : 'L${i + 1} · ${link && !slots[i].modelOnly ? "M+CLIP" : "M"} $d';
          final scores = [
            for (final (i, v) in ratings.indexed)
              if (v.isNotEmpty) '${labels[i]} — ${v.join(" / ")}',
          ].join('\n');
          final mode = ablate ? l.labAblate : l.labSweep;
          final baseline = [
            for (final (i, s) in slots.indexed)
              'L${i + 1} · ${s.label} · M ${s.lora.modelStrength}${s.modelOnly ? "" : " / CLIP ${s.lora.clipStrength}"}',
          ].join('\n');
          bool ready() =>
              mounted &&
              !_shuttingDown &&
              !_active &&
              _generationQueue.isEmpty &&
              WorkbenchComparison.canSubmitTo(
                base,
                _hasConnection ? _catalog?.url : null,
              );
          Future<void> run() async {
            if (plan == null || running || records.length > 1) return;
            if (base.parameters.referenceImages.values.any(
              (path) => path.isEmpty || !File(path).existsSync(),
            )) {
              refresh(() => message = l.wbReferenceMissing);
              return;
            }
            if (!ready()) {
              refresh(() => message = l.labBusy);
              return;
            }
            refresh(() {
              running = true;
              stop = false;
              message = '';
            });
            try {
              for (final job in plan) {
                if (stop || !ctx.mounted || !mounted || _shuttingDown) break;
                if (!ready()) {
                  message = l.labBusy;
                  break;
                }
                final label = caption(job.slot, job.weight);
                final done = Completer<BotJobResult>();
                _startQueuedRequest(
                  _QueuedGenerationRequest(
                    id: _nextQueueSeq++,
                    label: l.labTitle,
                    summary: label,
                    params: job.params,
                    presetId: base.presetId,
                    presetVersion: base.presetVersion,
                    labParent: base.firstPassTaskId,
                    botCompleter: done,
                  ),
                );
                final task = _task!;
                current = task;
                final completion = await done.future;
                if (completion.error != null) {
                  message = l.labFailed;
                  break;
                }
                final result = await task.done;
                if (!mounted || _shuttingDown || !ctx.mounted) return;
                if (result.status != ComfyUIGenerationStatus.completed ||
                    result.outputPath == null) {
                  message = l.labFailed;
                  break;
                }
                _updateComparison(() {
                  _experiment[base.taskId] = base;
                  _experiment[result.taskId] = result;
                });
                refresh(() {
                  records.add(result);
                  labels.add(label);
                  ratings.add({});
                });
              }
            } catch (_) {
              message = l.labFailed;
            } finally {
              if (ctx.mounted) refresh(() => running = false);
            }
          }

          Future<void> save() async {
            refresh(() {
              busy = true;
              message = '';
            });
            try {
              final text = [
                '$mode · Seed ${base.parameters.seed} · ${records.length - 1}/${plan?.length}',
                baseline,
                for (final (i, row) in ratings.indexed)
                  '${labels[i]}  ${row.join(" / ")}',
                if (notes.isNotEmpty) notes,
                if (summary.isNotEmpty) 'AI · $summary',
              ].join('\n');
              for (final s in ablate ? slots : [slots[target]]) {
                final name = s.lora.name;
                await _knowledge.saveExperiment(
                  name,
                  knowledgeHash(s.lora.sha256) ?? _knowledgeHash(name),
                  id,
                  text,
                  records.map((r) => r.taskId).toList(),
                  labels: labels,
                );
              }
              message = l.labSaved;
            } catch (_) {
              message = l.wbSettingsError;
            } finally {
              if (ctx.mounted) refresh(() => busy = false);
            }
          }

          Future<void> describe() async {
            final cfg = _penna.config;
            final llm = cfg?.config.agentChain.firstOrNull;
            if (cfg == null ||
                llm == null ||
                lab_config.isCliProtocol(llm.protocol) ||
                llm.model.isEmpty) {
              refresh(() => message = l.labAiError);
              return;
            }
            final body =
                'Summarize user ratings for this single seed LoRA test in $locale, under 120 words. A is the original, L1 etc. are anonymous slots. Never claim to see images. Separate observations from hypotheses and suggest a repeat test. No extrapolation.\n$mode\n$scores';
            final ok = await showDialog<bool>(
              context: ctx,
              builder: (d) => AlertDialog(
                title: Text('${l.labSend} · ${llm.model}'),
                content: SingleChildScrollView(child: SelectableText(body)),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(d),
                    child: Text(l.common_cancel),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(d, true),
                    child: Text(l.labAi),
                  ),
                ],
              ),
            );
            if (ok != true || !ctx.mounted || !mounted) return;
            refresh(() {
              busy = true;
              message = '';
            });
            try {
              final reply = await lab_router
                  .streamChat(
                    lab_http.LlmRequest(
                      protocol: llm.protocol,
                      baseUrl: llm.baseUrl,
                      model: llm.model,
                      apiKey: cfg.config.llmKey(llm.id),
                      messages: [
                        {'role': 'user', 'content': body},
                      ],
                      temperature: .2,
                    ),
                  )
                  .timeout(const Duration(seconds: 60))
                  .join();
              if (reply.trim().isEmpty || reply.length > 4000) {
                message = l.labAiError;
              } else {
                summary = reply.trim();
              }
            } catch (_) {
              message = l.labAiError;
            } finally {
              if (ctx.mounted) refresh(() => busy = false);
            }
          }

          return PopScope(
            canPop: !running && !busy,
            child: AlertDialog(
              title: Text('${l.labTitle} · Seed ${base.parameters.seed}'),
              content: SizedBox(
                width: 1120,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(l.labHint),
                      SelectableText('${base.serverUrl}\n$baseline'),
                      Wrap(
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            label: Text(l.labSweep),
                            selected: !ablate,
                            onSelected: locked
                                ? null
                                : (_) => refresh(() => ablate = false),
                          ),
                          ChoiceChip(
                            label: Text(l.labAblate),
                            selected: ablate,
                            onSelected: locked
                                ? null
                                : (_) => refresh(() => ablate = true),
                          ),
                        ],
                      ),
                      if (!ablate) ...[
                        DropdownButton<int>(
                          value: target,
                          isExpanded: true,
                          items: [
                            for (final (i, s) in slots.indexed)
                              DropdownMenuItem(
                                value: i,
                                child: Text(
                                  'L${i + 1} · ${s.label}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: locked
                              ? null
                              : (v) => refresh(() => target = v!),
                        ),
                        TextFormField(
                          initialValue: weights,
                          enabled: !locked,
                          maxLength: 120,
                          decoration: InputDecoration(labelText: l.labSweep),
                          onChanged: (v) => refresh(() => weights = v),
                        ),
                        if (!slots[target].modelOnly)
                          CheckboxListTile(
                            title: const Text('MODEL + CLIP'),
                            value: link,
                            onChanged: locked
                                ? null
                                : (v) => refresh(() => link = v!),
                          ),
                      ],
                      if (plan == null)
                        Text(l.labError)
                      else
                        Text(
                          plan
                              .map((j) => caption(j.slot, j.weight))
                              .join('   /   '),
                        ),
                      if (running || busy) const LinearProgressIndicator(),
                      LayoutBuilder(
                        builder: (context, box) {
                          final count = min(
                            records.length,
                            max(1, (box.maxWidth / 270).floor()),
                          );
                          final width =
                              (box.maxWidth - (count - 1) * 12) / count;
                          return Wrap(
                            spacing: 12,
                            runSpacing: 12,
                            children: [
                              for (final (i, r) in records.indexed)
                                SizedBox(
                                  width: width,
                                  child: WorkbenchCard(
                                    child: Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Column(
                                        children: [
                                          Text(labels[i]),
                                          InkWell(
                                            onTap: () => _hubZoom(ctx, r),
                                            child: SizedBox(
                                              height: width.clamp(220.0, 360.0),
                                              child: _workbenchResultImage(
                                                ctx,
                                                r,
                                                cacheWidth: 840,
                                              ),
                                            ),
                                          ),
                                          if (i > 0)
                                            TextButton(
                                              onPressed: running || busy
                                                  ? null
                                                  : () => _labCompare(base, r),
                                              child: const Text('A ↔ B'),
                                            ),
                                          ExpansionTile(
                                            title: Text(
                                              ratings[i].isEmpty
                                                  ? '☆ ${l.kbObserved}'
                                                  : '★ ${ratings[i].length}',
                                            ),
                                            children: [
                                              Wrap(
                                                spacing: 4,
                                                children: [
                                                  for (final tag
                                                      in l.labTags.split(','))
                                                    FilterChip(
                                                      label: Text(tag),
                                                      selected: ratings[i]
                                                          .contains(tag),
                                                      onSelected: busy
                                                          ? null
                                                          : (v) => refresh(() {
                                                              if (v) {
                                                                ratings[i].add(
                                                                  tag,
                                                                );
                                                              } else {
                                                                ratings[i]
                                                                    .remove(
                                                                      tag,
                                                                    );
                                                              }
                                                              summary = '';
                                                              message = '';
                                                            }),
                                                    ),
                                                ],
                                              ),
                                            ],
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
                      if (records.length > 1)
                        TextFormField(
                          enabled: !busy,
                          maxLength: 1000,
                          decoration: InputDecoration(labelText: l.kbObserved),
                          onChanged: (v) {
                            notes = v;
                            if (message.isNotEmpty) refresh(() => message = '');
                          },
                        ),
                      if (summary.isNotEmpty) SelectableText(summary),
                    ],
                  ),
                ),
              ),
              actions: [
                if (message.isNotEmpty) Text(message),
                if (running)
                  TextButton(
                    onPressed: () {
                      refresh(() => stop = true);
                      if (mounted &&
                          current != null &&
                          identical(_task, current)) {
                        _cancel();
                      }
                    },
                    child: Text(l.common_cancel),
                  ),
                if (running)
                  TextButton(
                    onPressed: stop ? null : () => refresh(() => stop = true),
                    child: Text(l.labStop),
                  ),
                if (!running && records.length == 1)
                  FilledButton(
                    onPressed: plan == null ? null : run,
                    child: Text('${l.labStart} · ${plan?.length ?? 0}'),
                  ),
                if (!running && records.length > 1) ...[
                  OutlinedButton(
                    onPressed: busy || scores.isEmpty ? null : describe,
                    child: Text(l.labAi),
                  ),
                  FilledButton(
                    onPressed: busy ? null : save,
                    child: Text(l.labSave),
                  ),
                ],
                TextButton(
                  onPressed: running || busy ? null : () => Navigator.pop(ctx),
                  child: Text(l.common_close),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
