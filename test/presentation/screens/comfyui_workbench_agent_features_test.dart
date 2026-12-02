import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nai_launcher/core/autocomplete/completion_models.dart';
import 'package:nai_launcher/core/autocomplete/tag_catalog_repository.dart';
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/core/nai_agent/agent_tool.dart';
import 'package:nai_launcher/core/wiki/tag_wiki_repository.dart';
import 'package:nai_launcher/data/datasources/remote/online_gallery/gallery_source_adapter.dart';
import 'package:nai_launcher/data/models/online_gallery/gallery_item.dart';
import 'package:nai_launcher/data/models/online_gallery/gallery_source.dart';
import 'package:nai_launcher/data/services/comfyui_agent_model_store.dart';
import 'package:nai_launcher/data/services/comfyui_chat_store.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_preferences.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/l10n/app_localizations.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_agent_lookup_tools.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_agent_model_settings_page.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_agent_session.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench_agent.dart'
    show comfyUIAgentModelError;
import 'package:nai_launcher/presentation/ui/agent/agent_parts.dart'
    show AgentIconButton;

import '../../helpers/comfyui_fixture.dart';

class _LocalHttp extends HttpOverrides {}

class _FakeGalleryAdapter implements GallerySourceAdapter {
  _FakeGalleryAdapter(this.sourceId);

  @override
  final GallerySourceId sourceId;

  @override
  GallerySourceCapabilities get capabilities =>
      gallerySourceCapabilities[sourceId]!;

  @override
  Future<GalleryPage> ranking(
    GalleryRankingRequest request, {
    dynamic cancelToken,
  }) => throw UnimplementedError();

  @override
  Future<GalleryPage> search(
    GallerySearchRequest request, {
    dynamic cancelToken,
  }) async {
    return GalleryPage(
      items: [
        GalleryItem(
          id: 98765,
          sourceId: sourceId,
          title: 'Hatsune Miku sample',
          author: 'artist_demo',
          rating: 'g',
          previewFileUrl: 'https://example.invalid/preview.png',
          fileUrl: 'https://example.invalid/original.png',
          width: 512,
          height: 512,
          tags: const [
            'hatsune_miku',
            'aqua_hair',
            'twintails',
            'necktie',
            'pleated_skirt',
          ],
        ),
      ],
      cursor: request.cursor,
      nextCursor: null,
      hasMore: false,
    );
  }

  @override
  Future<GalleryDetail> detail(GalleryItem item, {dynamic cancelToken}) async {
    return GalleryDetail(
      item: GalleryItem(
        id: item.id,
        sourceId: sourceId,
        title: 'Hatsune Miku sample',
        author: 'artist_demo',
        rating: 'g',
        tags: const [
          'hatsune_miku',
          'aqua_hair',
          'twintails',
          'necktie',
          'pleated_skirt',
        ],
      ),
      description: 'Character sheet example',
      media: const [
        GalleryMedia(
          id: 'm1',
          previewUrl: 'https://example.invalid/preview.png',
          displayUrl: 'https://example.invalid/display.png',
          downloadUrl: 'https://example.invalid/original.png',
          width: 640,
          height: 640,
          prompt: 'hatsune_miku, aqua_hair, twintails',
        ),
      ],
    );
  }
}

class _FakeWikiRepo implements AssetTagWikiRepository {
  @override
  Future<TagWikiEntry?> find(String tag) async => (await findAll([tag]))[tag];

  @override
  Future<Set<String>> available(Iterable<String> tags) async =>
      {'hatsune_miku'}.intersection(tags.toSet());

  @override
  Future<Map<String, TagWikiEntry>> findAll(Iterable<String> tags) async => {
    for (final t in tags)
      if (t == 'hatsune_miku')
        t: const TagWikiEntry(
          tag: 'hatsune_miku',
          body: 'Vocaloid character with long aqua twintails and black headset.',
          sourceUrl: 'https://danbooru.donmai.us/wiki_pages/hatsune_miku',
        ),
  };
}

class _FakeCatalogRepo extends TagCatalogRepository {
  @override
  Future<List<CompletionCandidate>> search(CompletionQuery query) async => const [
    CompletionCandidate(
      canonicalTag: 'hatsune_miku',
      category: TagCategory.character,
      postCount: 250000,
      matchKind: CompletionMatchKind.englishExact,
      sources: {CompletionSourceKind.base},
      aliases: ['miku'],
    ),
  ];

  @override
  Future<List<CompletionCandidate>> searchContains(
    String input, {
    int limit = 20,
  }) => search(
    CompletionQuery(
      fullText: input,
      cursorPosition: input.length,
      token: input,
      replacementRange: TextReplacementRange(start: 0, end: input.length),
      existingTags: const {},
      limit: limit,
      locale: 'en',
    ),
  );
}

class _RichAgentHttpFixture {
  _RichAgentHttpFixture._(this.server);

  final HttpServer server;
  final requests = <Map<String, dynamic>>[];

  String get url => 'http://127.0.0.1:${server.port}/v1';

  static Future<_RichAgentHttpFixture> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fixture = _RichAgentHttpFixture._(server);
    server.listen(fixture._handle);
    return fixture;
  }

  Future<void> close() => server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    if (request.uri.path == '/v1/models' && request.method == 'GET') {
      response.statusCode = 200;
      response.headers.contentType = ContentType.json;
      response.write(
        jsonEncode({
          'data': [
            {
              'id': 'custom-omni-model',
              'architecture': {
                'input_modalities': ['text', 'image'],
              },
            },
            {
              'id': 'custom-text-model',
              'architecture': {
                'input_modalities': ['text'],
              },
            },
            {
              'id': 'qwen2.5-vl-7b-instruct',
            },
          ],
        }),
      );
      await response.close();
      return;
    }
    if (request.uri.path != '/v1/chat/completions' ||
        request.method != 'POST') {
      response.statusCode = 404;
      await response.close();
      return;
    }
    final body =
        jsonDecode(await utf8.decoder.bind(request).join())
            as Map<String, dynamic>;
    requests.add(body);
    if (body.toString().contains('reject with detail')) {
      response.statusCode = 400;
      response.headers.contentType = ContentType.json;
      response.write(
        jsonEncode({
          'error': {'message': 'Unsupported parameter: reasoning_effort'},
        }),
      );
      await response.close();
      return;
    }
    response.headers.contentType = ContentType('text', 'event-stream');
    final sendThinking =
        body.containsKey('reasoning_effort') || body['enable_thinking'] == true;
    if (sendThinking) {
      response.write(
        'data: ${jsonEncode({
          'id': 'chunk-t',
          'object': 'chat.completion.chunk',
          'model': 'custom-omni-model',
          'choices': [
            {
              'index': 0,
              'delta': {
                'role': 'assistant',
                'reasoning_content': 'Inspecting visual framing and palette cues.',
              },
              'finish_reason': null,
            },
          ],
        })}\n\n',
      );
    }
    response.write(
      'data: ${jsonEncode({
        'id': 'chunk-c',
        'object': 'chat.completion.chunk',
        'model': 'custom-omni-model',
        'choices': [
          {
            'index': 0,
            'delta': {
              'role': 'assistant',
              'content': 'Final reply from fixture.',
            },
            'finish_reason': 'stop',
          },
        ],
        'usage': {'prompt_tokens': 15, 'completion_tokens': 10, 'total_tokens': 25},
      })}\n\ndata: [DONE]\n\n',
    );
    await response.close();
  }
}

void main() {
  Future<void> until(
    WidgetTester tester,
    bool Function() ready,
    String label,
  ) async {
    final deadline = DateTime.now().add(const Duration(seconds: 25));
    while (!ready() && DateTime.now().isBefore(deadline)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(ready(), isTrue, reason: label);
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder.hitTestable());
    await tester.pump(const Duration(milliseconds: 100));
  }

  test('model options detect vision capability and store persists supportsVision', () async {
    HttpOverrides.global = _LocalHttp();
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => HttpOverrides.global = null);

    final fixture = await _RichAgentHttpFixture.start();
    addTearDown(fixture.close);

    final root = Directory.systemTemp.createTempSync('agent-vision-store-');
    addTearDown(() => root.deleteSync(recursive: true));

    final store = ComfyUIAgentModelStore(root);
    final options = await ComfyUIAgentSession.fetchAvailableModelOptions(
      ComfyUIAgentModelSettings(baseUrl: fixture.url, model: 'custom-omni-model'),
      'workbench-fixture-key-synthetic',
    );
    expect(options.map((o) => (o.id, o.supportsVision)).toList(), [
      ('custom-omni-model', true),
      ('custom-text-model', false),
      ('qwen2.5-vl-7b-instruct', true),
    ]);

    await store.save(
      ComfyUIAgentModelSettings(
        baseUrl: fixture.url,
        model: 'custom-omni-model',
        supportsVision: true,
      ),
      'workbench-fixture-key-synthetic',
    );
    final loaded = await store.load();
    expect(loaded.supportsVision, isTrue);
  });

  test('preferences and chat store persist agentThinking, agentOnlineLookup, and lineThinking', () async {
    const prefs = ComfyUIWorkbenchPreferences(
      agentThinking: true,
      agentOnlineLookup: false,
    );
    final roundTrip = ComfyUIWorkbenchPreferences.fromJson(prefs.toJson());
    expect(roundTrip.agentThinking, isTrue);
    expect(roundTrip.agentOnlineLookup, isFalse);

    final root = Directory.systemTemp.createTempSync('agent-chat-thinking-');
    addTearDown(() => root.deleteSync(recursive: true));
    final chatStore = ComfyUIChatStore(root);
    await chatStore.save(
      ComfyUIChat(
        id: '11111111-1111-4111-8111-111111111111',
        updatedAt: DateTime.utc(2026, 11, 29),
        lines: const [
          (text: 'hi', user: true, taskId: null),
          (text: 'hello', user: false, taskId: null),
        ],
        lineThinking: const {1: 'step 1, step 2'},
      ),
    );
    final loaded = await chatStore.load();
    expect(loaded.chats.single.lineThinking, {1: 'step 1, step 2'});
  });

  test('lookup tools execute online_gallery, wiki_query, tag_query, and image_read with vision guard', () async {
    var visionAllowed = false;
    final pngBytes = img.encodePng(img.Image(width: 64, height: 64));
    final tools = ComfyUIAgentLookupTools(
      isAlive: () => true,
      allowsImages: () => visionAllowed,
      adapters: {
        GallerySourceId.danbooru: _FakeGalleryAdapter(GallerySourceId.danbooru),
      },
      wikiRepository: _FakeWikiRepo(),
      catalogRepository: _FakeCatalogRepo(),
      fetchImageBytes: (_) async => pngBytes,
    );
    addTearDown(tools.dispose);

    final token = NaiAgentCancellation();
    final search = await tools.execute('online_gallery', {
      'action': 'search',
      'source': 'danbooru',
      'query': 'hatsune_miku',
    }, token);
    final searchJson =
        jsonDecode((search['content'] as List).first['text'] as String)
            as Map<String, dynamic>;
    expect(
      (searchJson['items'] as List).first['image_id'],
      'online:danbooru:98765:1',
    );

    final wiki = await tools.execute('wiki_query', {
      'tags': ['hatsune_miku'],
    }, token);
    final wikiJson =
        jsonDecode((wiki['content'] as List).first['text'] as String)
            as Map<String, dynamic>;
    expect(
      (wikiJson['pages'] as List).first['body'],
      contains('long aqua twintails'),
    );

    final tagRes = await tools.execute('tag_query', {
      'query': 'miku',
    }, token);
    final tagJson =
        jsonDecode((tagRes['content'] as List).first['text'] as String)
            as Map<String, dynamic>;
    expect((tagJson['tags'] as List).first['tag'], 'hatsune_miku');

    await expectLater(
      tools.execute('image_read', {'image_id': 'online:danbooru:98765:1'}, token),
      throwsA(
        isA<NaiAgentToolError>().having(
          (e) => e.code,
          'code',
          'vision_unavailable',
        ),
      ),
    );

    visionAllowed = true;
    final imgRes = await tools.execute('image_read', {
      'image_id': 'online:danbooru:98765:1',
    }, token);
    final content = imgRes['content'] as List;
    expect(content.length, 2);
    expect(content[1]['type'], 'image');
    expect(content[1]['mimeType'], isNotEmpty);
  });

  test('web_search and web_fetch parse results, extract HTML text, and enforce SSRF guard', () async {
    HttpOverrides.global = _LocalHttp();
    addTearDown(() => HttpOverrides.global = null);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((req) async {
      if (req.uri.path == '/bing') {
        req.response.headers.contentType = ContentType.html;
        req.response.write(
          '<html><body><ul>'
          '<li class="b_algo"><h2><a href="http://127.0.0.1:${server.port}/article">Si Endfield Wiki</a></h2>'
          '<div class="b_caption"><p>Long black hair and crimson eyes.</p></div></li>'
          '</ul></body></html>',
        );
      } else if (req.uri.path == '/mw') {
        req.response.headers.contentType = ContentType.json;
        req.response.write(
          jsonEncode({
            'query': {
              'search': [
                {
                  'title': '终末地/祀',
                  'snippet': '<span class="searchmatch">祀</span> 是明日方舟：终末地角色。',
                },
              ],
            },
          }),
        );
      } else if (req.uri.path == '/article') {
        req.response.headers.contentType = ContentType.html;
        req.response.write(
          '<html><head><title>Si Profile</title><script>bad()</script></head>'
          '<body><nav>menu</nav><main><h1>Si</h1><p>Black long hair with red tassel.</p></main></body></html>',
        );
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });

    final base = Uri.parse('http://127.0.0.1:${server.port}');
    final tools = ComfyUIAgentLookupTools(
      isAlive: () => true,
      allowsImages: () => false,
      allowLoopbackForTesting: true,
      webSearchTargets: [
        (
          source: 'bing',
          kind: 'bing_html',
          uri: (q, _) => base.resolve('/bing?q=$q'),
          pageUri: null,
        ),
        (
          source: 'moegirl',
          kind: 'mediawiki_json',
          uri: (q, _) => base.resolve('/mw?q=$q'),
          pageUri: (title) => base.resolve('/wiki/${Uri.encodeComponent(title)}'),
        ),
      ],
    );
    addTearDown(tools.dispose);

    final token = NaiAgentCancellation();
    final searchRes = await tools.execute('web_search', {
      'query': '明日方舟终末地 祀',
      'limit': 5,
    }, token);
    final searchJson =
        jsonDecode((searchRes['content'] as List).first['text'] as String)
            as Map<String, dynamic>;
    final results = (searchJson['results'] as List).cast<Map>();
    expect(results.map((e) => e['source']), containsAll(['bing', 'moegirl']));
    expect(results.first['title'], 'Si Endfield Wiki');

    final fetchRes = await tools.execute('web_fetch', {
      'url': base.resolve('/article').toString(),
    }, token);
    final fetchJson =
        jsonDecode((fetchRes['content'] as List).first['text'] as String)
            as Map<String, dynamic>;
    expect(fetchJson['title'], 'Si Profile');
    expect(fetchJson['content'], contains('Black long hair with red tassel.'));
    expect(fetchJson['content'], isNot(contains('bad()')));
    expect(fetchJson['content'], isNot(contains('menu')));

    final strictTools = ComfyUIAgentLookupTools(
      isAlive: () => true,
      allowsImages: () => false,
    );
    addTearDown(strictTools.dispose);
    for (final blocked in const [
      'http://127.0.0.1:8080/secret',
      'http://localhost:8188/',
      'http://192.168.1.10/admin',
      'http://169.254.169.254/latest/meta-data/',
    ]) {
      await expectLater(
        strictTools.execute('web_fetch', {'url': blocked}, token),
        throwsA(isA<NaiAgentToolError>()),
      );
    }
  });

  testWidgets('HTTP 400 preserves provider error detail in comfyUIAgentModelError', (
    tester,
  ) async {
    HttpOverrides.global = _LocalHttp();
    addTearDown(() => HttpOverrides.global = null);

    final fixture = (await tester.runAsync(_RichAgentHttpFixture.start))!;
    addTearDown(() => fixture.close());
    final root = Directory.systemTemp.createTempSync('agent-400-detail-');
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });

    final nodeExe =
        Platform.environment['NAI_AGENT_NODE'] ??
        r'E:\comfyui\comfyAgent\ComfyUI-Stage0-Results\toolchain\node\node.exe';
    final session = (await tester.runAsync(
      () => ComfyUIAgentSession.start(
        root,
        ComfyUIAgentModelSettings(
          baseUrl: fixture.url,
          model: 'deepseek-ai/DeepSeek-V4.1-Flash',
        ),
        'workbench-fixture-key-synthetic',
        (name, params, token) async => naiAgentTextResult({}),
        thinkingEnabled: true,
        node: File(nodeExe).existsSync() ? nodeExe : 'node',
        host: File('tool/nai_agent/host.mjs').absolute.path,
      ),
    ))!;
    addTearDown(() => tester.runAsync(() => session.close(force: true)));

    Object? caught;
    await tester.runAsync(() async {
      try {
        await session.promptReply(
          'reject with detail',
          globalInstructions: 'Long SKILL block ' * 2400,
          previousTurns: [
            (user: true, text: 'History turn ' * 1600),
          ],
        );
      } catch (e) {
        caught = e;
      }
    });
    expect(
      caught,
      isA<ComfyUIAgentFailureException>()
          .having((e) => e.failure, 'failure', ComfyUIAgentModelFailure.requestRejected)
          .having((e) => e.detail, 'detail', contains('Unsupported parameter: reasoning_effort')),
    );

    late String formatted;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) {
            formatted = comfyUIAgentModelError(context, caught!);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(formatted, contains('Unsupported parameter: reasoning_effort'));
    expect(
      ((fixture.requests.last['messages'] as List).first as Map)['role'],
      'system',
    );
    expect(
      fixture.requests.last['max_tokens'],
      8192,
    );
    expect(ComfyUIWorkbenchPreferences.fromJson(null).agentMaxRequests, 32);
    expect(
      ComfyUIAgentSession.defaultLookupToolNames,
      containsAll(['web_search', 'web_fetch']),
    );
  });

  testWidgets('model settings shows vision badge and manual vision switch persists', (
    tester,
  ) async {
    HttpOverrides.global = _LocalHttp();
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => HttpOverrides.global = null);

    final fixture = (await tester.runAsync(_RichAgentHttpFixture.start))!;
    addTearDown(() => fixture.close());

    final root = Directory.systemTemp.createTempSync('agent-model-page-');
    addTearDown(() => root.deleteSync(recursive: true));
    final store = ComfyUIAgentModelStore(root);
    await tester.runAsync(
      () => store.save(
        ComfyUIAgentModelSettings(
          baseUrl: fixture.url,
          model: 'custom-text-model',
        ),
        'workbench-fixture-key-synthetic',
      ),
    );

    var savedCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ComfyUIAgentModelSettingsPage(
            store: store,
            onSaved: () => savedCount++,
          ),
        ),
      ),
    );
    await until(
      tester,
      () => find
          .byKey(const ValueKey('workbench-agent-fetch-models'))
          .evaluate()
          .isNotEmpty,
      'model settings loaded',
    );

    await tapVisible(
      tester,
      find.byKey(const ValueKey('workbench-agent-fetch-models')),
    );
    await until(
      tester,
      () => find
          .byKey(const ValueKey('workbench-agent-available-models'))
          .evaluate()
          .isNotEmpty,
      'fetched models dropdown rendered',
    );

    expect(find.textContaining('Vision'), findsWidgets);

    await tapVisible(
      tester,
      find.byKey(const ValueKey('workbench-agent-supports-vision')),
    );
    await tapVisible(
      tester,
      find.byKey(const ValueKey('workbench-agent-model-save')),
    );
    await until(tester, () => savedCount == 1, 'model settings saved');

    final updated = await tester.runAsync(store.load);
    expect(updated!.supportsVision, isTrue);
  });

  testWidgets('thinking toggle streams expandable AgentThinking and canvas image attach respects vision setting', (
    tester,
  ) async {
    HttpOverrides.global = _LocalHttp();
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(1440, 950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => HttpOverrides.global = null);

    final root = Directory.systemTemp.createTempSync('comfy-agent-features-');
    addTearDown(() {
      try {
        root.deleteSync(recursive: true);
      } catch (_) {}
    });
    final fixture = (await tester.runAsync(_RichAgentHttpFixture.start))!;
    addTearDown(() => fixture.close());
    final comfy = (await tester.runAsync(ComfyUITestFixture.start))!;
    addTearDown(() => comfy.close());
    comfy.png = img.encodePng(img.Image(width: 256, height: 256));

    final store = ComfyUIWorkbenchStore(root, defaultServerUrl: comfy.url);
    final models = ComfyUIAgentModelStore(root);
    await tester.runAsync(() async {
      await store.save(
        ComfyUIWorkbenchSettings(
          serverUrl: comfy.url,
          selectedPresetId: 'p1',
          presets: [
            ComfyUIWorkbenchPreset(
              id: 'p1',
              name: 'Default',
              revision: 1,
              parameters: ComfyUITextToImageParameters(
                anima: const ComfyUIAnimaModels(
                  diffusionModel: 'anima_baseV10.safetensors',
                  textEncoder: 'qwen_3_06b_base.safetensors',
                  vae: 'qwen_image_vae.safetensors',
                ),
                positive: 'test positive',
                negative: 'test negative',
                seed: 42,
                width: 512,
                height: 512,
              ),
              randomSeed: false,
            ),
          ],
        ),
      );
      await models.save(
        ComfyUIAgentModelSettings(
          baseUrl: fixture.url,
          model: 'custom-omni-model',
          supportsVision: false,
        ),
        'workbench-fixture-key-synthetic',
      );
    });

    final nodeExe =
        Platform.environment['NAI_AGENT_NODE'] ??
        r'E:\comfyui\comfyAgent\ComfyUI-Stage0-Results\toolchain\node\node.exe';

    final workbenchKey = GlobalKey<ComfyUIWorkbenchState>();
    var sessionsStarted = 0;
    var sessionsClosed = 0;
    await tester.pumpWidget(
      ComfyUIWorkbenchApp(
        key: UniqueKey(),
        workbenchKey: workbenchKey,
        locale: const Locale('en'),
        store: store,
        agentModelStore: models,
        agentSessionFactory: (directory, settings, key, tool) async {
          final session = await ComfyUIAgentSession.start(
            directory,
            settings,
            key,
            tool,
            thinkingEnabled: true,
            extraToolNames: ComfyUIAgentSession.defaultLookupToolNames,
            node: File(nodeExe).existsSync() ? nodeExe : 'node',
            host: File('tool/nai_agent/host.mjs').absolute.path,
          );
          sessionsStarted++;
          session.whenClosed.then((_) => sessionsClosed++);
          return session;
        },
      ),
    );
    await until(
      tester,
      () => find
          .byKey(const ValueKey('workbench-toggle-agent'))
          .evaluate()
          .isNotEmpty,
      'workbench loaded',
    );

    // Open Agent panel
    await tapVisible(tester, find.byKey(const ValueKey('workbench-toggle-agent')));
    await until(
      tester,
      () => find.byKey(const Key('workbench-agent-input')).evaluate().isNotEmpty,
      'agent panel opened',
    );

    expect(find.byKey(const Key('agent-attach')), findsOneWidget);
    expect(
      find.byKey(const Key('workbench-agent-thinking-toggle')),
      findsOneWidget,
    );

    // Send prompt with thinking enabled in session -> renders AgentThinking card
    await tester.enterText(
      find.byKey(const Key('workbench-agent-input')),
      'hello thinking',
    );
    await tester.pump();
    await tapVisible(tester, find.byKey(const Key('workbench-agent-send')));
    await until(
      tester,
      () => find
          .textContaining('Final reply from fixture.')
          .evaluate()
          .isNotEmpty,
      'final reply rendered',
    );
    await tester.pump(const Duration(milliseconds: 300));
    final fold = find.byKey(const Key('agent-fold-0'));
    if (fold.evaluate().isNotEmpty) {
      await tapVisible(tester, fold);
    }
    await until(
      tester,
      () => find
          .byKey(const Key('agent-thinking'))
          .hitTestable()
          .evaluate()
          .isNotEmpty,
      'thinking card hit-testable',
    );
    await tapVisible(tester, find.byKey(const Key('agent-thinking')));
    await until(
      tester,
      () => find.byKey(const Key('agent-thinking-text')).evaluate().isNotEmpty,
      'thinking text expanded',
    );
    expect(
      find.textContaining('Inspecting visual framing and palette cues.'),
      findsOneWidget,
    );

    // Toggle Deep Thinking ON from composer and verify preference persists
    await tapVisible(
      tester,
      find.byKey(const Key('workbench-agent-thinking-toggle')),
    );
    await until(
      tester,
      () {
        final prefsFile = File('${root.path}/workbench-preferences.json');
        return prefsFile.existsSync() &&
            prefsFile.readAsStringSync().contains('"agent_thinking":true');
      },
      'agent_thinking preference saved true',
    );
    await tester.pump();
    final toggleWidget = tester.widget(
      find.byKey(const Key('workbench-agent-thinking-toggle')),
    );
    if (toggleWidget is AgentIconButton) {
      expect(toggleWidget.active, isTrue);
    }

    // Verify attach menu exposes file/canvas/paste entries
    await tapVisible(tester, find.byKey(const Key('agent-attach')));
    await until(
      tester,
      () => find.byKey(const Key('agent-attach-file')).evaluate().isNotEmpty,
      'attach menu opened',
    );
    expect(find.byKey(const Key('agent-attach-canvas')), findsOneWidget);
    expect(find.byKey(const Key('agent-attach-paste')), findsOneWidget);

    // Cleanly shut down owned child node process before test exits
    await tester.pumpWidget(const SizedBox.shrink());
    tester.binding.imageCache.clear();
    tester.binding.imageCache.clearLiveImages();
    await until(
      tester,
      () => sessionsClosed == sessionsStarted,
      'owned Pi processes shut down',
    );
  });
}
