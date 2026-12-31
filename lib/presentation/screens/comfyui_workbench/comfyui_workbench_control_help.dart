part of 'comfyui_workbench.dart';

// This default is owner-authored handoff content, not a permission policy.
String _externalAgentDefault(String base) =>
    r'''你现在是我的 ComfyUI 工作台外部控制 Agent。

工作台运行目录：
{base}

首先阅读：
tools\ly\README.md
tools\ly\STYLE.md

通过工作台提供的 MCP 或 CLI 接口操作。

要求：
1. 不使用鼠标、键盘模拟或 GUI 自动化。
2. 不绕过工作台直接操作 ComfyUI 服务。
3. 不读取本地私人图片、聊天记录、密钥及其他无关文件。
4. 只使用我主动提供的参考图和本次授权的生成结果。
5. 先检查工作台连接状态及授权范围。
6. 自行查询可用模型、LoRA 和组合。
7. 优先利用已有知识档案，缺失时才进行获授权的资料搜索。
8. 对于未知来源的 LoRA，不要编造效果说明。
9. 自行设计提示词、参数和 LoRA 权重。
10. 固定种子，逐轮生成、观察、评价和优化。
11. 保留当前最佳结果，避免盲目重复生成。
12. 遇到暂停、额度耗尽或目标达成时停止。
13. 如果没有视觉能力，请明确告知我，不要虚构图片评价。

最终向我汇报：
- 最佳生成结果
- 完整正向及负向提示词
- 模型和 LoRA 配方
- 采样参数与种子
- 各轮改进情况
- 与目标之间仍然存在的差距

未经允许不要修改工作台源码、程序文件或现有配置。'''
        .replaceAll('{base}', base);

extension _ExternalControlHelp on ComfyUIWorkbenchState {
  Future<void> _showAgentInstructions() async {
    final l = context.l10n;
    final initial = _externalAgentDefault(
      p.dirname(Platform.resolvedExecutable),
    );
    final String? custom;
    try {
      custom = await widget.store.loadExternalAgentGuide();
    } catch (_) {
      if (mounted) _agentHelpNotice(l.lyHelpFailed);
      return;
    }
    if (!mounted) return;
    final text = TextEditingController(text: custom ?? initial);
    final route = DialogRoute<void>(
      context: context,
      builder: (dialog) {
        bool editing = false, saving = false;
        return StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: Text(l.lyGuideTitle),
            content: SizedBox(
              width: 700,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(l.lyGuideHint),
                  const SizedBox(height: 8),
                  Flexible(
                    child: TextField(
                      controller: text,
                      readOnly: !editing,
                      minLines: 5,
                      maxLines: 18,
                      maxLength: editing ? 32000 : null,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving
                    ? null
                    : () async {
                        try {
                          await Clipboard.setData(
                            ClipboardData(text: text.text),
                          );
                          if (mounted) _agentHelpNotice(l.common_copied);
                        } catch (_) {
                          if (mounted) _agentHelpNotice(l.lyControlCopyFailed);
                        }
                      },
                child: Text(l.common_copy),
              ),
              if (!editing)
                TextButton(
                  onPressed: () => update(() => editing = true),
                  child: Text(l.common_edit),
                ),
              if (editing)
                TextButton(
                  onPressed: saving ? null : () => text.text = initial,
                  child: Text(l.common_reset),
                ),
              if (editing)
                FilledButton(
                  onPressed: saving
                      ? null
                      : () async {
                          update(() => saving = true);
                          try {
                            await widget.store.saveExternalAgentGuide(
                              text.text,
                            );
                            if (dialog.mounted) Navigator.pop(dialog);
                          } catch (_) {
                            if (dialog.mounted) update(() => saving = false);
                            if (mounted) _agentHelpNotice(l.lyHelpFailed);
                          }
                        },
                  child: Text(l.common_save),
                ),
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(dialog),
                child: Text(l.common_close),
              ),
            ],
          ),
        );
      },
    );
    await Navigator.of(context).push(route);
    await route.completed;
    text.dispose();
  }

  void _agentHelpNotice(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _showAgentCommands(String node, String script) async {
    final l = context.l10n;
    try {
      // Offline machine-readable help: no HTTP call, model, session or token.
      final result = await Process.run(
        node,
        [script, '--help'],
        runInShell: false,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(const Duration(seconds: 8));
      if (result.exitCode != 0) throw const FormatException();
      final entries =
          ((jsonDecode(result.stdout as String) as Map)['commands'] as List)
              .cast<Map>();
      if (!mounted) return;
      String q = '';
      await showDialog<void>(
        context: context,
        builder: (dialog) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: Text(l.lyCommandsTitle),
            content: SizedBox(
              width: 710,
              height: 510,
              child: Column(
                children: [
                  TextField(
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: l.lyFindCommand,
                    ),
                    onChanged: (v) => update(() => q = v.trim().toLowerCase()),
                  ),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final t in entries)
                          if (('${t['name']} ${t['cli']} ${t['description']}')
                              .toLowerCase()
                              .contains(q))
                            ExpansionTile(
                              title: SelectableText(t['name'] as String),
                              subtitle: Text('CLI: ${t['cli'] ?? t['name']}'),
                              children: [
                                Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: SelectableText(
                                    '${t['description']}\n\n${const JsonEncoder.withIndent("  ").convert(t['inputSchema'])}',
                                  ),
                                ),
                              ],
                            ),
                      ],
                    ),
                  ),
                  const SelectableText(
                    r'tools\ly\README.md  ·  tools\ly\STYLE.md',
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(l.common_close),
              ),
            ],
          ),
        ),
      );
    } catch (_) {
      if (mounted) _agentHelpNotice(l.lyHelpFailed);
    }
  }
}
