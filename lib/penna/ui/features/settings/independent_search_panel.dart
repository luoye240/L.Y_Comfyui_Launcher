part of 'settings_llm_section.dart';

class SearchPanel extends StatelessWidget {
  const SearchPanel({super.key, required this.service});
  final ConfigService service;
  @override
  Widget build(BuildContext context) {
    final cfg = service.config;
    final active = cfg.usableSearch;
    return PennaCard(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          const Icon(Icons.travel_explore, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('联网搜索', style: titleStyle),
                Text(
                  !cfg.webSearch
                      ? '已关闭'
                      : active.isEmpty
                      ? '尚未配置搜索引擎，点击配置'
                      : active.join(' → '),
                  style: hintStyle,
                ),
              ],
            ),
          ),
          TextButton(
            key: const ValueKey('configure-search'),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => WorkbenchSearchSettings(service),
            ),
            child: const Text('配置与测试'),
          ),
          Switch(
            value: cfg.webSearch,
            onChanged: (v) =>
                service.update(service.config.copyWith(webSearch: v)),
          ),
        ],
      ),
    );
  }
}

class WorkbenchSearchSettings extends StatefulWidget {
  const WorkbenchSearchSettings(
    this.service, {
    super.key,
    this.embedded = false,
  });
  final bool embedded;
  final ConfigService service;
  @override
  State<WorkbenchSearchSettings> createState() =>
      _WorkbenchSearchSettingsState();
}

class _WorkbenchSearchSettingsState extends State<WorkbenchSearchSettings> {
  late AppConfig draft = widget.service.config;
  bool busy = false;
  String status = '';
  List<String> tools = [];
  late final hub = McpHub(() => draft);
  void put(String key, String value) => setState(() {
    draft = draft.setField('search.$key', value);
    status = '';
  });
  void move(int i, int step) {
    final order = draft.searchOrder;
    order.insert(i + step, order.removeAt(i));
    put('order', order.join(','));
  }

  Future<void> test([String? only]) async {
    setState(() {
      busy = true;
      status = '测试中…';
    });
    try {
      var cfg = draft.copyWith(webSearch: true);
      if (only != null) {
        cfg = cfg
            .setField('search.mode', ['原生', 'MCP'].contains(only) ? only : '独立')
            .setField('search.order', only)
            .setField('search.fallback', 'off');
      }
      if (only != null && !cfg.usableSearch.contains(only)) {
        setState(() => status = '$only 尚未配置');
        return;
      }
      final res = await IndependentSearch().run(
        cfg,
        'ComfyUI official documentation',
        test: true,
        native: (q) async {
          for (final llm in webSearchChain(cfg)) {
            final probe = await probeSearch(
              probeRequest(widget.service, llm, llm.models.first),
              streamChat,
            );
            if (probe.error == null) return (text: llm.name, failed: false);
            if (cfg.option('fallback', 'on') == 'off') break;
          }
          return (text: '未连接', failed: true);
        },
        mcp: (q) => runSearchMcp(hub, cfg.option('mcp'), q),
      );
      if (mounted) {
        setState(
          () => status = res.failed
              ? res.text
              : '连接成功 · ${res.text.split('\n').first}',
        );
      }
    } catch (_) {
      if (mounted) setState(() => status = '测试失败，请检查网络和配置');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget flag(String key, String label) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    dense: true,
    title: Text(label),
    value: draft.option(key, 'on') == 'on',
    onChanged: (v) => put(key, v ? 'on' : 'off'),
  );
  Widget pick(String key, String label, int def, List<int> list) =>
      DropdownButton<int>(
        value: draft.limit(key, def, list.last),
        items: [
          for (final v in list)
            DropdownMenuItem(value: v, child: Text('$label $v')),
        ],
        onChanged: (v) => put(key, '$v'),
      );
  Widget input(String key, String label, {bool secret = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: TextFormField(
      key: ValueKey('search-$key-${key == 'mcp' ? tools.join() : ''}'),
      initialValue: secret ? draft.searchKey(key) : draft.option(key),
      obscureText: secret,
      enableSuggestions: false,
      autocorrect: false,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      onChanged: (v) {
        if (secret) {
          draft = draft.setSecret('search.$key', v.trim());
          setState(() => status = '');
        } else {
          put(key, v.trim());
        }
      },
    ),
  );
  void save() {
    var cfg = widget.service.config.copyWith(webSearch: draft.webSearch);
    for (final e in draft.fields.entries.where(
      (e) => e.key.startsWith('search.'),
    )) {
      cfg = cfg.setField(e.key, e.value);
    }
    for (final name in keyedSearchProviders) {
      cfg = cfg.setSecret('search.$name', draft.searchKey(name));
    }
    widget.service.update(cfg);
    if (widget.embedded) {
      setState(() => status = '设置已应用');
      widget.service.flushed().then((_) {
        if (mounted) setState(() => status = widget.service.lastError ?? '已保存');
      });
    } else {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = draft.searchOrder;
    final content = SizedBox(
      width: widget.embedded ? double.infinity : 560,
      child: AbsorbPointer(
        absorbing: busy,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('启用联网搜索'),
              subtitle: const Text('聊天模型与搜索引擎可以分别配置。测试会发送固定公开查询，可能消耗额度。'),
              value: draft.webSearch,
              onChanged: (v) =>
                  setState(() => draft = draft.copyWith(webSearch: v)),
            ),
            Wrap(
              spacing: 6,
              children: [
                for (final mode in ['自动', '独立', '原生', 'MCP'])
                  ChoiceChip(
                    label: Text(switch (mode) {
                      '自动' => '智能选择',
                      '独立' => '独立引擎',
                      '原生' => '模型原生',
                      _ => 'MCP',
                    }),
                    selected: draft.option('mode', '自动') == mode,
                    onSelected: (_) => put('mode', mode),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            const Text('搜索顺序 · 自动跳过未配置的服务'),
            for (final (i, name) in order.indexed)
              Row(
                children: [
                  Text('${i + 1}   $name'),
                  const Spacer(),
                  if (draft
                      .copyWith(webSearch: true)
                      .usableSearch
                      .contains(name))
                    const Icon(
                      Icons.check_circle_outline,
                      color: Colors.green,
                      size: 16,
                    ),
                  IconButton(
                    icon: const Icon(Icons.arrow_upward, size: 16),
                    onPressed: i > 0 ? () => move(i, -1) : null,
                  ),
                  IconButton(
                    icon: const Icon(Icons.arrow_downward, size: 16),
                    onPressed: i + 1 < order.length ? () => move(i, 1) : null,
                  ),
                  TextButton(
                    onPressed: () => test(name),
                    child: const Text('测试'),
                  ),
                ],
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('使用 DuckDuckGo 网页搜索'),
              subtitle: const Text('无需密钥，可能受到访问限制。开启后会将查询词发送给 DuckDuckGo。'),
              value: draft.option('ddg') == 'on',
              onChanged: (v) => put('ddg', v ? 'on' : 'off'),
            ),
            for (final name in keyedSearchProviders)
              input(
                name,
                '${name == "Brave"
                    ? "Brave Search"
                    : name == "Jina Search"
                    ? "Jina Search / Reader"
                    : name} API Key',
                secret: true,
              ),
            input('url', 'SearXNG 地址（需启用 JSON）'),
            input('mcp', 'MCP 搜索工具名（支持 query 或 q）'),
            TextButton(
              onPressed: () async {
                await hub.refresh();
                if (!mounted) return;
                setState(() {
                  tools = [
                    for (final tool in hub.tools)
                      if (tool.name.toLowerCase().contains('search')) tool.name,
                  ];
                  status = tools.isEmpty ? '没有发现已启用的搜索工具' : '';
                });
              },
              child: const Text('列出已启用的 MCP 搜索工具'),
            ),
            Wrap(
              children: [
                for (final name in tools)
                  ActionChip(
                    label: Text(name),
                    onPressed: () {
                      tools = [];
                      put('mcp', name);
                    },
                  ),
              ],
            ),
            flag('fallback', '搜索失败时切换下一项'),
            flag('read', '允许读取公开 HTTPS 网页正文'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('优先用 Jina Reader 读取正文'),
              subtitle: const Text(
                '共用 Jina 密钥。会向 Jina 发送公开网页地址，可能消耗额度。含查询参数或片段的链接仅允许直接读取。',
              ),
              value: draft.option('jinaReader') == 'on',
              onChanged: (v) => put('jinaReader', v ? 'on' : 'off'),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('网页读取 · Fake-IP 兼容'),
              subtitle: const Text(
                '仅在使用可信的 Fake-IP 代理时开启，允许公开 HTTPS 域名解析到 198.18.0.0/15。',
              ),
              value: draft.option('fakeIp') == 'on',
              onChanged: (v) => put('fakeIp', v ? 'on' : 'off'),
            ),
            flag('archive', '优先使用已分享的 LoRA 知识档案'),
            flag('sources', '在聊天搜索记录中展示来源网址'),
            flag('cache', '缓存普通搜索结果（仅在内存中）'),
            Wrap(
              spacing: 18,
              children: [
                pick('count', '结果数', 5, List.generate(10, (i) => i + 1)),
                pick('round', '每轮查询', 3, [1, 2, 3, 4, 5, 6]),
                pick('hours', '缓存小时', 24, [1, 6, 12, 24, 48, 72, 168]),
              ],
            ),
            if (status.isNotEmpty) SelectableText(status),
          ],
        ),
      ),
    );
    final buttons = <Widget>[
      if (!widget.embedded)
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
      OutlinedButton(
        onPressed: busy ? null : () => test(),
        child: const Text('测试联网'),
      ),
      FilledButton(onPressed: busy ? null : save, child: const Text('保存')),
    ];
    if (widget.embedded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionHeading('联网搜索', '选择搜索服务并测试，修改后点击保存。原生模型在 API 管理中选择。'),
          PennaCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Material(type: MaterialType.transparency, child: content),
                const Divider(height: 24),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  children: buttons,
                ),
              ],
            ),
          ),
        ],
      );
    }
    return AlertDialog(
      title: const Text('联网搜索'),
      scrollable: true,
      content: content,
      actions: buttons,
    );
  }
}
