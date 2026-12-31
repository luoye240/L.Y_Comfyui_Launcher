part of 'comfyui_workbench.dart';

/// Not exported or persisted. The Agent receives only an opaque grant id.
class _ControlReferenceGrant {
  const _ControlReferenceGrant({
    required this.id,
    required this.workflowDigest,
    required this.serverUrl,
    required this.upload,
  });

  final String id;
  final String workflowDigest;
  final String serverUrl;
  final ComfyUIReferenceUpload upload;
}

extension _ExternalControlReferences on ComfyUIWorkbenchState {
  Set<String> _controlReferenceDenials() {
    final c = _controlCenter;
    return {
      ...c.retiredReferenceKeys,
      for (final flow in c.references.entries)
        for (final grant in flow.value.entries)
          if (c.referenceEdits[flow.key]?[grant.key]?.id != grant.value.id)
            'ref:${flow.key}:${grant.key}:${grant.value.id}',
    };
  }

  void _publishControlReferences() {
    final c = _controlCenter;
    c.retiredReferenceKeys.addAll(_controlReferenceDenials());
    c.references = Map.unmodifiable({
      for (final e in c.referenceEdits.entries)
        e.key: Map<String, _ControlReferenceGrant>.unmodifiable(e.value),
    });
  }

  Future<void> _showControlReferencePicker(
    String workflowId,
    WorkflowTemplate workflow, {
    String? mode,
  }) async {
    final c = _controlCenter;
    if (c.busy || c.fromScript || !mounted || _shuttingDown) return;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final endpoint = _hasConnection ? _catalog?.url : null;
    if (endpoint == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            zh
                ? '请先连接 ComfyUI，再授权参考图。'
                : 'Connect ComfyUI before approving a reference.',
          ),
        ),
      );
      return;
    }
    final digest = controlWorkflowDigest(workflow);
    final slots = _controlReferenceSlots(
      workflow,
      mode: mode ?? (controlGptAstraProfile(workflow) ? 'image' : null),
    );
    if (slots.isEmpty) return;
    String? status;
    await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, update) => AlertDialog(
          title: Text(zh ? '授权本次会话的参考图' : 'Approve session references'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    zh
                        ? '仅传给工作台已连接的 ComfyUI。Agent 不会收到图片、原路径或文件名。应用授权后，仅在这个输入实际参与出图时使用。'
                        : 'Only the connected ComfyUI receives an approved reference. The Agent gets no bytes, local path, or file name. It is usable after applying scope and only for an active input.',
                  ),
                  for (final slot in slots)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(slot.label),
                      subtitle: Text('#${slot.nodeId} · ${slot.id}'),
                      trailing: Wrap(
                        spacing: 6,
                        children: [
                          if (c.referenceEdits[workflowId]?.containsKey(
                                slot.id,
                              ) ==
                              true)
                            IconButton(
                              tooltip: zh ? '撤销' : 'Remove',
                              onPressed: () {
                                c.referenceEdits[workflowId]!.remove(slot.id);
                                c.scopeDirty = true;
                                c.refresh();
                                update(() {});
                              },
                              icon: const Icon(Icons.close),
                            ),
                          OutlinedButton(
                            onPressed: () async {
                              try {
                                final pick = await FilePicker.platform
                                    .pickFiles(
                                      type: FileType.custom,
                                      allowedExtensions: const [
                                        'png',
                                        'jpeg',
                                        'jpg',
                                        'webp',
                                      ],
                                      allowMultiple: false,
                                      lockParentWindow: true,
                                    );
                                final selected = pick?.files.single;
                                final path = selected?.path;
                                if (selected == null ||
                                    path == null ||
                                    !dialog.mounted ||
                                    !mounted ||
                                    _shuttingDown)
                                  return;
                                const max = 25 << 20;
                                final ext = p.extension(path).toLowerCase();
                                if (selected.size < 1 ||
                                    selected.size > max ||
                                    !{
                                      '.png',
                                      '.jpeg',
                                      '.jpg',
                                      '.webp',
                                    }.contains(ext)) {
                                  throw const FormatException(
                                    'invalid_reference',
                                  );
                                }
                                final input = await File(path).open();
                                late final Uint8List data;
                                try {
                                  // Bounded even if the chosen file changes during reading.
                                  data = await input.read(max + 1);
                                } finally {
                                  await input.close();
                                }
                                if (!dialog.mounted ||
                                    !mounted ||
                                    _shuttingDown)
                                  return;
                                if (data.lengthInBytes > max ||
                                    !_matchesControlImage(ext, data)) {
                                  throw const FormatException(
                                    'invalid_reference',
                                  );
                                }
                                var otherBytes = 0;
                                for (final flow in c.referenceEdits.entries) {
                                  for (final entry in flow.value.entries) {
                                    if (flow.key == workflowId &&
                                        entry.key == slot.id)
                                      continue;
                                    otherBytes +=
                                        entry.value.upload.bytes.lengthInBytes;
                                  }
                                }
                                if (otherBytes + data.lengthInBytes >
                                    (100 << 20)) {
                                  update(
                                    () => status = zh
                                        ? '超过本次会话的 100 MiB 上限，请先撤销不需要的参考图。'
                                        : 'This session allows up to 100 MiB. Remove an unused reference first.',
                                  );
                                  return;
                                }
                                c.referenceEdits.putIfAbsent(
                                  workflowId,
                                  () => {},
                                )[slot.id] = _ControlReferenceGrant(
                                  id: const Uuid().v4(),
                                  workflowDigest: digest,
                                  serverUrl: endpoint,
                                  upload: (
                                    bytes: data.asUnmodifiableView(),
                                    extension: ext,
                                  ),
                                );
                                c.scopeDirty = true;
                                c.refresh();
                                update(() => status = null);
                              } catch (_) {
                                if (dialog.mounted) {
                                  update(
                                    () => status = zh
                                        ? '无法读取图片，请选择 25 MiB 以内的 PNG、JPEG 或 WebP。'
                                        : 'Choose a readable PNG, JPEG or WebP up to 25 MiB.',
                                  );
                                }
                              }
                            },
                            child: Text(
                              c.referenceEdits[workflowId]?.containsKey(
                                        slot.id,
                                      ) ==
                                      true
                                  ? (zh ? '换图' : 'Replace')
                                  : (zh ? '选图' : 'Choose'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (status case final message?) Text(message),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(),
              child: Text(zh ? '完成' : 'Done'),
            ),
          ],
        ),
      ),
    );
  }
}

bool _matchesControlImage(String ext, Uint8List bytes) {
  bool header(List<int> prefix, [int offset = 0]) =>
      bytes.length >= offset + prefix.length &&
      List.generate(
        prefix.length,
        (i) => bytes[i + offset] == prefix[i],
      ).every((v) => v);
  return switch (ext) {
    '.png' => header(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
    '.jpg' || '.jpeg' => header(const [0xFF, 0xD8, 0xFF]),
    '.webp' =>
      header(const [0x52, 0x49, 0x46, 0x46]) &&
          header(const [0x57, 0x45, 0x42, 0x50], 8),
    _ => false,
  };
}
