import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:nai_launcher/penna/data/services/config_service.dart';
import 'package:nai_launcher/penna/ui/features/settings/settings_llm_section.dart';
import 'package:nai_launcher/penna/ui/features/studio/studio_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/penna/core/harness/independent_search.dart';
import 'package:nai_launcher/penna/data/models/app_config.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';

class _RealHttp extends HttpOverrides {}

class _Config extends ConfigService {
  _Config(this.value) : super(dir: Directory.systemTemp);
  AppConfig value;
  @override
  AppConfig get config => value;
  @override
  void update(AppConfig next) {
    value = next;
    notifyListeners();
  }
}

void main() {
  test(
    'fake-ip compatibility only for public hostnames with benchmark-only answers',
    () {
      final ip = InternetAddress('198.18.0.4');
      expect(publicAddress(ip), isFalse);
      expect(fakeDnsAnswers(Uri.parse('https://example.org'), [ip]), isTrue);
      expect(fakeDnsAnswers(Uri.parse('https://198.18.0.4'), [ip]), isFalse);
      expect(fakeDnsAnswers(Uri.parse('https://test.local'), [ip]), isFalse);
      expect(
        fakeDnsAnswers(Uri.parse('https://example.org'), [
          ip,
          InternetAddress('10.0.0.1'),
        ]),
        isFalse,
      );
    },
  );
  if (const bool.fromEnvironment('WORKBENCH_PUBLIC_SEARCH_PROBE')) {
    test('public web smoke probe without stored credentials', () async {
      final config = const AppConfig()
          .setField('search.ddg', 'on')
          .setField('search.fakeIp', 'on');
      for (final q in [
        'ComfyUI official documentation',
        'web_read https://example.org/',
      ]) {
        final result = await HttpOverrides.runWithHttpOverrides(
          () => IndependentSearch().run(config, q, test: true),
          _RealHttp(),
        );
        final kind = q.startsWith('web_read') ? 'page' : 'search';
        print('PROBE $kind: ${result.failed ? result.text : "OK"}');
      }
    });
  }
  testWidgets('search settings persist opt-in without touching real service', (
    tester,
  ) async {
    final service = _Config(const AppConfig());
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SearchPanel(service: service)),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('configure-search')));
    await tester.pumpAndSettle();
    final ddg = find.text('使用 DuckDuckGo 网页搜索');
    await tester.ensureVisible(ddg);
    await tester.pumpAndSettle();
    await tester.tap(ddg);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(service.config.usableSearch, ['DuckDuckGo']);
  });
  test(
    'optional public search parses wrapped links without credentials',
    () async {
      final web = IndependentSearch(
        fetch: (u, h, b, page) async {
          expect(u.host, 'html.duckduckgo.com');
          expect(h.containsKey('Authorization'), isFalse);
          return '<div class="result"><a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.org%2F">Title</a><p class="result__snippet">example</p></div>';
        },
      );
      final result = await web.run(
        const AppConfig().setField('search.ddg', 'on'),
        'hello',
      );
      expect(result.text, contains('https://example.org/'));
    },
  );
  test(
    'real studio web-search loop can read shared knowledge without model search',
    () async {
      final service = _Config(const AppConfig());
      final vm = StudioViewModel(
        config: service,
        streamChat: (_) => const Stream<String>.empty(),
      );
      addTearDown(vm.dispose);
      vm.archiveLookup = (op, name, note) async =>
          (text: 'found $name', failed: false);
      expect(vm.webSearchGuide, contains('lora_search'));
      final r = await vm.lookupFor(
        '<web-search>knowledge_search demo</web-search>',
      );
      expect(r?.text, contains('found demo'));
      service.update(service.config.copyWith(webSearch: false));
      expect(vm.webSearchGuide, isEmpty);
    },
  );

  final cfg = const AppConfig()
      .setSecret('search.Tavily', 'test-a')
      .setSecret('search.Brave', 'test-b');
  test('display only filename across platforms', () {
    expect(workflowLoraLabel(r'folder\sub/name.v2.safetensors'), 'name.v2');
    expect(workflowLoraLabel('a.b'), 'a.b');
  });
  test(
    'Tavily and Brave are independent of native APIs, fallback strips secrets and caches',
    () async {
      final calls = <String>[];
      final web = IndependentSearch(
        fetch: (u, h, b, page) async {
          calls.add(u.host);
          if (u.host == 'api.tavily.com') {
            expect(h['Authorization'], 'Bearer test-a');
            expect(b?['query'], 'hello');
            throw const SearchProblem('HTTP 401');
          }
          expect(h['Authorization'], isNull);
          expect(h['X-Subscription-Token'], 'test-b');
          return '{"web":{"results":[{"title":"Title","url":"https://example.org/link","description":"<b>summary</b>"}]}}';
        },
      );
      expect(cfg.usableSearch, ['Tavily', 'Brave']);
      final r = await web.run(cfg, 'hello');
      expect(r.text, contains('https://example.org/link'));
      expect(r.text, contains('summary'));
      expect((await web.run(cfg, 'hello')).text, startsWith('[缓存]'));
      expect(calls, ['api.tavily.com', 'api.search.brave.com']);
      final error = await web.run(
        cfg.setField('search.fallback', 'off'),
        'hello',
      );
      expect(error.failed, isTrue);
      expect(error.text, 'Tavily · HTTP 401');
      expect(jsonEncode(cfg.toJson()), isNot(contains('test-a')));
    },
  );
  test('SearXNG JSON endpoint, network disabled, no local paths', () async {
    int calls = 0;
    final web = IndependentSearch(
      fetch: (uri, h, b, page) async {
        calls++;
        expect(uri.path, '/searx/search');
        expect(uri.queryParameters['format'], 'json');
        return '{"results":[{"url":"https://example.org/","content":"hit"}]}';
      },
    );
    final local = cfg
        .setField('search.url', 'http://localhost:8080/searx/')
        .setField('search.order', 'SearXNG');
    expect((await web.run(local, 'hello')).text, contains('hit'));
    expect(
      (await web.run(local.copyWith(webSearch: false), 'hello')).failed,
      isTrue,
    );
    expect((await web.run(local, r'C:\private\image.png')).failed, isTrue);
    expect(calls, 1);
  });
  test('read public pages, reject local targets, strip scripts', () async {
    final web = IndependentSearch(
      fetch: (u, h, b, page) async =>
          '<main>readable<script>secret</script></main>',
    );
    for (final ip in [
      '127.0.0.1',
      '10.1.1.2',
      '169.254.169.254',
      '192.168.0.3',
      '::1',
      '::ffff:127.0.0.1',
      'fc00::1',
    ]) {
      expect(publicAddress(InternetAddress(ip)), isFalse);
    }
    for (final url in [
      'file:///tmp',
      'http://example.org',
      'https://127.0.0.1',
      'https://user:pass@example.org',
      'https://[::1]',
    ]) {
      expect((await web.run(cfg, 'web_read $url')).failed, isTrue);
    }
    final r = await web.run(cfg, 'web_read https://example.org/');
    expect(r.text, contains('readable'));
    expect(r.text, isNot(contains('secret')));
  });
  test(
    'archive tools never fall through to external search; MCP and native selectable',
    () async {
      final web = IndependentSearch(
        fetch: (u, h, b, page) async => throw StateError('unexpected'),
      );
      final r = await web.run(
        cfg,
        'knowledge_save abc|text',
        archive: (op, name, note) async {
          expect(op, 'knowledge_save');
          expect(name, 'abc');
          expect(note, 'text');
          return (text: 'ok', failed: false);
        },
      );
      expect(r.text, 'ok');
      expect((await web.run(cfg, 'lora_search abc')).failed, isTrue);
      final m = cfg
          .setField('search.mcp', 'mcp_test_search')
          .setField('search.mode', 'MCP');
      expect(
        (await web.run(
          m,
          'hello',
          mcp: (q) async => (text: 'found', failed: false),
        )).text,
        '[MCP] found',
      );
      const native = AppConfig(
        llms: [
          LlmProfile(
            id: 'x',
            name: 'x',
            model: 'mock',
            baseUrl: 'https://api.openai.com/v1',
          ),
        ],
      );
      expect(
        (await web.run(
          native,
          'hello',
          native: (q) async => (text: 'found', failed: false),
        )).text,
        '[原生] found',
      );
    },
  );
}
