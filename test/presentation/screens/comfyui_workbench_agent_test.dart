import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/data/services/comfyui_agent_model_store.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_agent_session.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';

import '../../helpers/comfyui_agent_model_fixture.dart';
import '../../helpers/comfyui_fixture.dart';

class _LocalHttp extends HttpOverrides {}

Finder _key(String name) => find.byKey(ValueKey('workbench-$name'));
bool _isVisible(Finder finder) => finder.evaluate().isNotEmpty;

Future<void> _until(
  WidgetTester tester,
  bool Function() ready,
  String label,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (!ready() && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(ready(), isTrue, reason: label);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder.hitTestable());
  await tester.pump(const Duration(milliseconds: 250));
}

void main() {
  testWidgets(
    'Pi proposes prompts and only the workbench confirmation posts a task',
    (tester) async {
      HttpOverrides.global = _LocalHttp();
      FlutterSecureStorage.setMockInitialValues({});
      ComfyUIAgentSession.debugDefaultPromptTimeout = const Duration(
        seconds: 45,
      );
      addTearDown(() => ComfyUIAgentSession.debugDefaultPromptTimeout = null);
      tester.view.physicalSize = const Size(1440, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() => HttpOverrides.global = null);
      final root = Directory.systemTemp.createTempSync('comfy-agent-widget-');
      final model = (await tester.runAsync(ComfyUIAgentModelFixture.start))!;
      final comfy = (await tester.runAsync(ComfyUITestFixture.start))!;
      final alternate = (await tester.runAsync(ComfyUITestFixture.start))!;
      final alternateChoices =
          alternate.nodes['LoraLoader']!['lora_name'] as List;
      (alternateChoices.first as List).remove('first.safetensors');
      comfy.png = image.encodePng(image.Image(width: 512, height: 512));

      final store = ComfyUIWorkbenchStore(root, defaultServerUrl: comfy.url);
      final models = ComfyUIAgentModelStore(root);
      var sessionsStarted = 0;
      var sessionsClosed = 0;
      final original = ComfyUITextToImageParameters(
        anima: const ComfyUIAnimaModels(
          diffusionModel: 'anima_baseV10.safetensors',
          textEncoder: 'qwen_3_06b_base.safetensors',
          vae: 'qwen_image_vae.safetensors',
        ),
        positive: 'preset positive',
        negative: 'preset negative',
        seed: 42,
        width: 512,
        height: 512,
        loras: const [
          ComfyUILora(
            name: 'first.safetensors',
            modelStrength: 0.7,
            clipStrength: 0,
          ),
        ],
      );
      await tester.runAsync(() async {
        await store.save(
          ComfyUIWorkbenchSettings(
            serverUrl: comfy.url,
            selectedPresetId: 'original',
            presets: [
              ComfyUIWorkbenchPreset(
                id: 'original',
                name: 'With LoRA',
                revision: 2,
                parameters: original,
                randomSeed: false,
              ),
              ComfyUIWorkbenchPreset(
                id: 'alternate',
                name: 'Other preset',
                revision: 1,
                parameters: ComfyUITextToImageParameters.fromJson({
                  ...original.toJson(),
                  'loras': <Map<String, dynamic>>[],
                }),
                randomSeed: false,
              ),
            ],
          ),
        );
        await models.save(
          ComfyUIAgentModelSettings.validated(model.url, 'fixture-model'),
          ComfyUIAgentModelFixture.key,
        );
      });
      addTearDown(() async {
        await model.close();
        await comfy.close();
        await alternate.close();
        try {
          await root.delete(recursive: true);
        } on FileSystemException catch (error) {
          if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
          // The Flutter tester may keep PNG mappings open until it exits.
          debugPrint('Windows PNG fixture retained in ${root.path}');
        }
      });

      Future<void> open() async {
        await tester.pumpWidget(
          ComfyUIWorkbenchApp(
            locale: const Locale('en'),
            store: store,
            agentModelStore: models,
            agentSessionFactory: (directory, settings, key, tool) async {
              final runtime =
                  Platform.environment['COMFYUI_TEST_AGENT_RUNTIME'];
              final session = await ComfyUIAgentSession.start(
                directory,
                settings,
                key,
                tool,
                node: runtime == null
                    ? Platform.environment['NAI_AGENT_NODE'] ?? 'node'
                    : File('$runtime/node.exe').absolute.path,
                host: File(
                  runtime == null
                      ? 'tool/nai_agent/host.mjs'
                      : '$runtime/host.mjs',
                ).absolute.path,
              );
              sessionsStarted++;
              session.whenClosed.then((_) => sessionsClosed++);
              return session;
            },
          ),
        );
        await _until(
          tester,
          () => _isVisible(find.byTooltip('ComfyUI · Connected · 0.46.2')),
          'workbench connected',
        );
        await tester.tap(_key('toggle-agent'));
        await tester.pump();
        await _until(
          tester,
          () => _isVisible(_key('agent-input')),
          'Agent conversation ready',
        );
      }

      final send = _key('agent-send');
      final card = _key('agent-card');
      final confirm = _key('agent-confirm');
      bool confirmEnabled() =>
          _isVisible(confirm) &&
          tester.widget<FilledButton>(confirm).onPressed != null;

      Future<void> ask(String input) async {
        await _until(
          tester,
          () => _isVisible(_key('agent-input')),
          'Agent conversation ready',
        );
        await tester.enterText(_key('agent-input'), input);
        await _tap(tester, send);
        await _until(
          tester,
          () => _isVisible(send) && !_isVisible(_key('agent-stop')),
          'Pi response for $input',
        );
      }

      Future<void> choose(String name) async {
        final list = find.byKey(const PageStorageKey('workbench-editor'));
        final scrollable = find
            .descendant(of: list, matching: find.byType(Scrollable))
            .first;
        tester.state<ScrollableState>(scrollable).position.jumpTo(0);
        await tester.pump();
        await _tap(tester, _key('workflow'));
        await _tap(tester, find.text(name).hitTestable().last);
      }

      Future<void> connect(String url) async {
        await _tap(tester, _key('connection-entry'));
        await tester.enterText(_key('address'), url);
        await _tap(tester, _key('connect'));
        await _until(
          tester,
          () => _isVisible(find.byTooltip('ComfyUI · Connected · 0.46.2')),
          'switched ComfyUI',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }

      await open();
      expect(_key('agent-new'), findsOneWidget);
      expect(_key('agent-model'), findsNothing);
      expect(_key('agent-import-workflow'), findsNothing);
      await tester.enterText(_key('agent-input'), 'Unsent draft');
      await _tap(tester, _key('settings'));
      await _until(
        tester,
        () => _isVisible(_key('agent-check')),
        'model settings page',
      );
      final apiKey = tester.widget<TextField>(_key('agent-api-key'));
      expect(apiKey.obscureText, isTrue);
      expect(apiKey.controller!.text, isEmpty);
      await _tap(tester, _key('agent-model-save'));
      await _until(
        tester,
        () => _isVisible(find.text('Model settings saved.')),
        'settings saved with the existing key',
      );
      await _tap(tester, _key('agent-check'));
      await _until(
        tester,
        () => _isVisible(
          find.text('Authentication succeeded and the model is listed.'),
        ),
        'authenticated model catalog',
      );
      await _tap(tester, _key('workspace-tab'));
      expect(
        tester.widget<TextField>(_key('agent-input')).controller!.text,
        'Unsent draft',
      );
      await ask('overwrite the preset');
      expect(card, findsNothing);
      expect(comfy.posts, isEmpty);
      expect(model.requests, isNotEmpty);
      final names = (model.requests.first['tools'] as List).map(
        (item) => item['function']['name'],
      );
      expect(
        names,
        unorderedEquals([
          'comfyui_generation_settings',
          'comfyui_prepare_draft',
          'comfyui_task_status',
        ]),
      );

      await tester.enterText(_key('agent-input'), 'Draft across tabs');
      await _tap(tester, _key('agent-tab-instructions'));
      for (final (scope, value) in const [
        ('global', 'Global fixture palette'),
        ('session', 'Conversation-only fixture palette'),
      ]) {
        await _tap(tester, _key('agent-edit-$scope'));
        await tester.enterText(_key('instruction-text'), value);
        await _tap(tester, _key('instruction-save'));
        await _until(
          tester,
          () => find.text(value).evaluate().isNotEmpty,
          '$scope instructions saved',
        );
      }
      await _tap(tester, _key('agent-tab-conversation'));
      expect(
        tester.widget<TextField>(_key('agent-input')).controller!.text,
        'Draft across tabs',
      );
      final beforeDraft = model.requests.length;
      await ask('draw a mountain observatory');
      expect(model.requests, hasLength(beforeDraft + 1));
      expect(
        jsonEncode(model.requests.last),
        contains('Global fixture palette'),
      );
      expect(
        jsonEncode(model.requests.last),
        contains('Conversation-only fixture palette'),
      );
      await _tap(tester, _key('agent-tab-artifacts'));
      expect(_key('agent-pending-artifact'), findsOneWidget);
      await _tap(tester, _key('agent-pending-artifact'));
      expect(card, findsOneWidget);
      expect(confirmEnabled(), isTrue);
      expect(comfy.posts, isEmpty);
      expect(find.textContaining('1. first.safetensors'), findsOneWidget);
      await choose('Other preset');
      expect(confirmEnabled(), isFalse);
      expect(comfy.posts, isEmpty);
      await choose('With LoRA');
      expect(confirmEnabled(), isFalse);
      await connect(alternate.url);
      await _tap(tester, _key('agent-refresh'));
      expect(confirmEnabled(), isFalse);
      expect(
        find.text('Missing LoRAs on this instance\nfirst.safetensors'),
        findsOneWidget,
      );
      expect(alternate.posts, isEmpty);
      await connect(comfy.url);
      await _tap(tester, _key('agent-refresh'));
      expect(confirmEnabled(), isTrue);
      tester.view.physicalSize = const Size(840, 620);
      await tester.pump();
      expect(confirmEnabled(), isTrue);
      await tester.enterText(_key('agent-positive'), 'edited by the user');
      await tester.ensureVisible(confirm);
      final click = tester.widget<FilledButton>(confirm).onPressed!;
      click();
      click();
      await _until(
        tester,
        () => comfy.posts.length == 1,
        'exactly one accepted POST',
      );
      expect(alternate.posts, isEmpty);
      final agentPost = comfy.posts.single;
      final graph = agentPost['prompt'] as Map<String, dynamic>;
      final lora = graph.values.singleWhere(
        (node) => node['class_type'] == 'LoraLoader',
      )['inputs'];
      expect(lora['lora_name'], 'first.safetensors');
      expect(lora['strength_model'], 0.7);
      expect(lora['strength_clip'], 0);
      expect(
        graph.values.any(
          (node) => node['inputs']['text'] == 'edited by the user',
        ),
        isTrue,
      );

      await tester.runAsync(
        () async => comfy.complete(agentPost['prompt_id'] as String),
      );
      await _until(
        tester,
        () => _isVisible(find.text('View in canvas')),
        'conversation image',
      );
      tester.view.physicalSize = const Size(1440, 950);
      await tester.pump();
      await _tap(tester, _key('agent-tab-artifacts'));
      final galleryLink = find.text('Locate in gallery');
      await tester.ensureVisible(galleryLink);
      await _tap(tester, galleryLink);
      expect(find.text('Located result'), findsOneWidget);
      expect(_key('local-gallery'), findsOneWidget);
      final galleryId = (await tester.runAsync(
        () => ComfyUIGenerationStore(store.taskDirectory).listCompleted(),
      ))!.single.taskId;
      expect(_key('gallery-$galleryId'), findsOneWidget);
      await _tap(tester, _key('workspace-tab'));
      await _tap(tester, _key('agent-tab-conversation'));
      await showWorkbenchGalleryCount(tester);
      expect(tester.widget<Text>(_key('gallery-count')).data, '1');
      final record = store.taskDirectory
          .listSync(recursive: true)
          .whereType<File>()
          .singleWhere((file) => file.path.endsWith('.json'));
      final saved = jsonDecode(record.readAsStringSync()) as Map;
      expect(saved['source'], 'agent');
      expect(saved['preset_id'], 'original');
      expect(saved['parameters']['seed'], 42);
      await ask('status');
      expect(
        model.toolResults.any((result) => result.contains('completed')),
        isTrue,
      );

      await ask('draw another picture');
      final conversation = find
          .descendant(
            of: _key('agent-conversation'),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        _key('agent-reject').hitTestable(),
        260,
        scrollable: conversation,
      );
      await _tap(tester, _key('agent-reject'));
      expect(card, findsNothing);
      await ask('unauthorized');
      expect(
        find.text('Model API rejected the key (401). Check Model & API.'),
        findsOneWidget,
      );
      expect(card, findsNothing);
      expect(comfy.posts, hasLength(1));

      await ask('fixture payment required');
      expect(
        find.textContaining('HTTP 402'),
        findsOneWidget,
        reason:
            'Visible provider feedback: ${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data).where((text) => text?.contains('Model') ?? false).toList()}',
      );
      await ask('fixture rate limited');
      expect(find.textContaining('HTTP 429'), findsOneWidget);
      expect(card, findsNothing);
      expect(comfy.posts, hasLength(1));

      final beforeSlow = model.requests.length;
      await tester.enterText(_key('agent-input'), 'slow fixture request');
      await _tap(tester, send);
      await _until(
        tester,
        () => model.requests.length > beforeSlow,
        'pending model request',
      );
      await _tap(tester, _key('agent-stop'));
      expect(find.text('Model request stopped.'), findsOneWidget);
      expect(card, findsNothing);
      expect(comfy.posts, hasLength(1));

      final beforeTimeout = model.requests.length;
      await tester.enterText(_key('agent-input'), 'slow fixture request');
      await _tap(tester, send);
      await _until(
        tester,
        () => model.requests.length > beforeTimeout,
        'model timeout fixture',
      );
      await tester.pump(const Duration(seconds: 46));
      await tester.pump();
      expect(
        find.text('Model request timed out. You can send it again.'),
        findsOneWidget,
      );
      expect(card, findsNothing);
      expect(comfy.posts, hasLength(1));

      await _tap(tester, _key('agent-new'));
      await ask('new chat picture');
      expect(
        jsonEncode(model.requests.last),
        contains('Global fixture palette'),
      );
      expect(
        jsonEncode(model.requests.last),
        isNot(contains('Conversation-only fixture palette')),
      );
      expect(find.textContaining('1. first.safetensors'), findsOneWidget);
      await _tap(tester, _key('agent-new'));
      expect(card, findsNothing);
      await ask('second chat picture');
      expect(find.textContaining('1. first.safetensors'), findsOneWidget);
      await _tap(tester, _key('agent-new'));
      expect(comfy.posts, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
      await open();
      await _tap(tester, _key('agent-open-history'));
      final earlier = find.descendant(
        of: _key('agent-history'),
        matching: find.text('new chat picture'),
      );
      await _until(
        tester,
        () => _isVisible(earlier),
        'saved conversation after restart',
      );
      await _tap(tester, earlier);
      await ask('follow-up on resumed chat');
      expect(jsonEncode(model.requests.last), contains('new chat picture'));
      await _tap(tester, _key('agent-new'));
      await ask('after restarting');
      expect(find.textContaining('1. first.safetensors'), findsOneWidget);
      expect(comfy.posts, hasLength(1));
      await showWorkbenchGalleryCount(tester);
      expect(tester.widget<Text>(_key('gallery-count')).data, '1');

      await _tap(tester, _key('agent-new'));
      await tester.enterText(_key('positive'), 'edited by the user');
      await _tap(tester, _key('prompt-tab-negative'));
      await tester.enterText(_key('negative'), 'text, watermark');
      await _tap(tester, _key('generate'));
      await _until(
        tester,
        () => comfy.posts.length == 2,
        'manual equivalent task',
      );
      expect(comfy.posts.last['prompt'], graph);
      await tester.runAsync(
        () async => comfy.complete(comfy.posts.last['prompt_id'] as String),
      );
      await _until(
        tester,
        () => tester.widget<Text>(_key('gallery-count')).data == '2',
        'manual result saved',
      );
      expect(
        File('${root.path}/agent-model.json').readAsStringSync(),
        isNot(contains(ComfyUIAgentModelFixture.key)),
      );
      expect(
        (await tester.runAsync(
          store.load,
        ))!.selectedPreset!.parameters.positive,
        'preset positive',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      tester.binding.imageCache.clear();
      tester.binding.imageCache.clearLiveImages();
      await _until(
        tester,
        () => sessionsClosed == sessionsStarted,
        'owned Pi processes shut down',
      );
    },
  );
}
