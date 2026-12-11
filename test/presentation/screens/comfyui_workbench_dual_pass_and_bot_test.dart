import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/core/comfyui/comfyui_text_to_image.dart';
import 'package:nai_launcher/data/services/comfyui_lora_combo.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/penna/core/harness/draft_block.dart';
import 'package:nai_launcher/penna/core/harness/providers/openai_provider.dart';
import 'package:nai_launcher/penna/data/models/app_config.dart';
import 'package:nai_launcher/penna/ui/features/studio/prompt_pane.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench_bot_server.dart';

import '../../helpers/comfyui_fixture.dart';

class _LocalHttp extends HttpOverrides {}

Future<({int status, Map<String, dynamic> body})> _httpJson(
  String method,
  Uri uri, {
  String? token,
  Map<String, Object?>? payload,
}) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(method, uri);
    if (token != null) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    if (payload != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(payload));
    }
    final res = await req.close();
    final text = await utf8.decodeStream(res);
    return (
      status: res.statusCode,
      body: (jsonDecode(text) as Map).cast<String, dynamic>(),
    );
  } finally {
    client.close(force: true);
  }
}

void main() {
  test('splitDrafts parses pass="2" and AppConfig persists pass2PresetId', () {
    const reply = '''
Here are both passes:
<draft page="新" name="夕阳女孩">
【主体】1girl standing by the sea
</draft>
<draft pass="2" name="夕阳女孩">
【精绘】detailed silk dress, sunset rim lighting
</draft>
''';
    final parsed = splitDrafts(reply);
    expect(parsed.drafts.length, 2);
    expect(parsed.drafts[0].pass, 1);
    expect(parsed.drafts[0].sections.single.label, '主体');
    expect(parsed.drafts[1].pass, 2);
    expect(parsed.drafts[1].sections.single.label, '精绘');

    const customPreset = AgentPreset(
      id: 'p2-refine',
      name: '二采精绘',
      systemPrompt: 'refine pass 2',
      tools: <String>{},
    );
    final cfg = const AppConfig()
        .addPreset(customPreset)
        .copyWith(pass2PresetId: 'p2-refine');
    final roundTrip = AppConfig.fromJson(cfg.toJson());
    expect(roundTrip.pass2PresetId, 'p2-refine');
    expect(roundTrip.pass2Preset.id, 'p2-refine');

    final afterDelete = roundTrip.removePreset('p2-refine');
    expect(afterDelete.pass2PresetId, isNot('p2-refine'));
    expect(afterDelete.pass2PresetId, afterDelete.presets.first.id);

    expect(thinkingLevels, contains('off'));
    final offCfg = AppConfig.fromJson(
      cfg.copyWith(thinking: 'off').toJson(),
    );
    expect(offCfg.thinking, 'off');
    expect(
      openAiEffort(
        const LlmRequest(
          baseUrl: 'https://api.openai.com/v1',
          model: 'gpt-5.1',
          apiKey: 'k',
          messages: [],
          effort: 'off',
        ),
      ),
      'none',
    );
    expect(
      openAiEffort(
        const LlmRequest(
          baseUrl: 'https://api.deepseek.com/v1',
          model: 'deepseek-chat',
          apiKey: 'k',
          messages: [],
          effort: 'off',
        ),
      ),
      isNull,
    );
  });

  test(
    'WorkbenchBotServer enforces auth, read-only LoRA selection, boundaries, isolation, reverse, save, and generate',
    () async {
      HttpOverrides.global = _LocalHttp();
      addTearDown(() => HttpOverrides.global = null);

      final dir = Directory.systemTemp.createTempSync('bot-gw-');
      addTearDown(() async {
        try {
          await dir.delete(recursive: true);
        } on FileSystemException catch (e) {
          if (!Platform.isWindows || e.osError?.errorCode != 32) rethrow;
        }
      });

      final sampleImg = File('${dir.path}${Platform.pathSeparator}out.png')
        ..writeAsBytesSync(const [137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3]);

      var pass2Ready = false;
      var allowReverse = false;
      var allowSave = false;
      var queueCount = 0;
      final savedPrompts = <({String title, String text, String category})>[];
      final reverseCalls = <({String mode, String filename, String? model})>[];
      final genRequests = <BotGenerateRequest>[];

      const comboA = ComfyUILoraCombo(
        id: 'combo-a',
        name: 'Anime Glow',
        folder: 'Styles',
        loras: [
          ComfyUILora(
            name: 'glow.safetensors',
            modelStrength: 0.75,
            clipStrength: 0.75,
          ),
        ],
      );

      final server = WorkbenchBotServer(
        WorkbenchBotHost(
          comfyConnected: () => true,
          pass1WorkflowName: () => 'WF_Pass1',
          pass2WorkflowName: () => pass2Ready ? 'WF_Pass2' : null,
          pass2Ready: () => pass2Ready,
          defaultWidth: () => 832,
          defaultHeight: () => 1216,
          queuePending: () => queueCount,
          queueRunning: () => queueCount > 0,
          sizePresets: () => const [
            (label: '竖图', width: 832, height: 1216),
          ],
          loadLoraCombos: () async => const [comboA],
          savePrompt: ({required title, required text, String category = 'QQBot'}) {
            savedPrompts.add((title: title, text: text, category: category));
            return 'prompt-1';
          },
          reversePrompt: ({
            required mode,
            required bytes,
            required filename,
            String? model,
          }) async {
            reverseCalls.add((mode: mode, filename: filename, model: model));
            return (text: '1girl, beach ($mode)', model: 'wd14', error: null);
          },
          submitGeneration: (req) {
            genRequests.add(req);
            return (
              jobId: 'job-${genRequests.length}',
              done: Future<BotJobResult>.value((
                images: [
                  (
                    pass: req.dualPass ? 2 : 1,
                    filename: 'out.png',
                    path: sampleImg.path,
                  ),
                ],
                durationMs: 1200,
                error: null,
              )),
              error: null,
              statusCode: HttpStatus.accepted,
            );
          },
        ),
      );
      addTearDown(server.dispose);

      const token = 'secret-bot-token';
      await server.applyPolicy(
        enabled: true,
        port: 0,
        token: token,
        maxWidth: 1536,
        maxHeight: 1536,
        maxQueue: 2,
        allowReverse: allowReverse,
        allowSavePrompt: allowSave,
      );
      final baseUrl = 'http://127.0.0.1:${server.boundPort}';

      // 1. Health open; protected routes require Bearer token
      final health = await _httpJson('GET', Uri.parse('$baseUrl/api/v1/health'));
      expect(health.status, 200);
      expect(health.body['ok'], isTrue);

      final unauth = await _httpJson('GET', Uri.parse('$baseUrl/api/v1/state'));
      expect(unauth.status, 401);

      // 2. Settings boundary: over maxSide and pass2 without workflow configured
      final badSize = await _httpJson(
        'POST',
        Uri.parse('$baseUrl/api/v1/settings'),
        token: token,
        payload: {'session_id': 's1', 'width': 4096},
      );
      expect(badSize.status, 400);
      expect(badSize.body['code'], 'INVALID_SIZE');

      final noPass2 = await _httpJson(
        'POST',
        Uri.parse('$baseUrl/api/v1/settings'),
        token: token,
        payload: {'session_id': 's1', 'dual_pass': true},
      );
      expect(noPass2.status, 400);
      expect(noPass2.body['code'], 'PASS2_NOT_CONFIGURED');

      // 3. Read-only LoRA combo list & select; mutation paths absent (404)
      final combos = await _httpJson(
        'GET',
        Uri.parse('$baseUrl/api/v1/lora-combos'),
        token: token,
      );
      expect(combos.status, 200);
      expect(((combos.body['data'] as Map)['combos'] as List).length, 1);

      final badSelect = await _httpJson(
        'POST',
        Uri.parse('$baseUrl/api/v1/lora-combos/select'),
        token: token,
        payload: {'session_id': 's1', 'combo_id': 'nonexistent'},
      );
      expect(badSelect.status, 404);
      expect(badSelect.body['code'], 'COMBO_NOT_FOUND');

      final deletedRoute = await _httpJson(
        'POST',
        Uri.parse('$baseUrl/api/v1/lora-combos/delete'),
        token: token,
        payload: {'combo_id': 'combo-a'},
      );
      expect(deletedRoute.status, 404);

      final okSelect = await _httpJson(
        'POST',
        Uri.parse('$baseUrl/api/v1/lora-combos/select'),
        token: token,
        payload: {'session_id': 's1', 'combo_name': 'Anime Glow'},
      );
      expect(okSelect.status, 200);

      // Session isolation: s2 must still have null combo_id
      final s2State = await _httpJson(
        'GET',
        Uri.parse('$baseUrl/api/v1/state?session_id=s2'),
        token: token,
      );
      final s2Session = (s2State.body['data'] as Map)['bot_session'] as Map;
      expect(s2Session['combo_id'], isNull);

      // 4. Permission switches: save & reverse blocked when false, allowed when true
      final blockedSave = await _httpJson(
        'POST',
        Uri.parse('$baseUrl/api/v1/prompts/save'),
        token: token,
        payload: {'title': 'T1', 'positive': '1girl'},
      );
      expect(blockedSave.status, 403);

      final blockedRev = await _httpJson(
        'POST',
        Uri.parse('$baseUrl/api/v1/reverse-prompt'),
        token: token,
        payload: {'mode': 'tag', 'image_path': sampleImg.path},
      );
      expect(blockedRev.status, 403);

      allowReverse = true;
      allowSave = true;
      pass2Ready = true;
      await server.applyPolicy(
        enabled: true,
        port: server.boundPort!,
        token: token,
        maxWidth: 1536,
        maxHeight: 1536,
        maxQueue: 2,
        allowReverse: allowReverse,
        allowSavePrompt: allowSave,
      );

      final okSave = await _httpJson(
        'POST',
        Uri.parse('$baseUrl/api/v1/prompts/save'),
        token: token,
        payload: {'title': '海岸女孩', 'positive': '1girl, sea breeze'},
      );
      expect(okSave.status, 200);
      expect(savedPrompts.single.title, '海岸女孩');
      expect(savedPrompts.single.category, 'QQBot');

      final okRev = await _httpJson(
        'POST',
        Uri.parse('$baseUrl/api/v1/reverse-prompt'),
        token: token,
        payload: {'mode': 'nl', 'image_path': sampleImg.path},
      );
      expect(okRev.status, 200);
      expect(reverseCalls.single.mode, 'nl');
      expect((okRev.body['data'] as Map)['text'], '1girl, beach (nl)');

      // 5. Queue cap & isolated dual-pass generation + base64 job lookup
      queueCount = 2;
      final fullRes = await _httpJson(
        'POST',
        Uri.parse('$baseUrl/api/v1/generate'),
        token: token,
        payload: {'session_id': 's1', 'positive': '1girl'},
      );
      expect(fullRes.status, 429);
      expect(fullRes.body['code'], 'QUEUE_FULL');

      queueCount = 0;
      final genRes = await _httpJson(
        'POST',
        Uri.parse('$baseUrl/api/v1/generate'),
        token: token,
        payload: {
          'session_id': 's1',
          'positive': 'sunset portrait',
          'dual_pass': true,
          'width': 900,
          'height': 1200,
          'wait_seconds': 5,
          'include_base64': true,
        },
      );
      expect(genRes.status, 200);
      expect(genRequests.single.dualPass, isTrue);
      expect(genRequests.single.combo?.id, 'combo-a');
      expect(genRequests.single.width, 896); // snapped to 16px
      final genData = genRes.body['data'] as Map<String, dynamic>;
      expect(genData['status'], 'completed');
      final imgs = genData['images'] as List;
      expect((imgs.first as Map)['base64'], isNotEmpty);

      final jobCheck = await _httpJson(
        'GET',
        Uri.parse('$baseUrl/api/v1/jobs/job-1?include_base64=1'),
        token: token,
      );
      expect(jobCheck.status, 200);
      expect((jobCheck.body['data'] as Map)['status'], 'completed');
      expect(server.auditEntries, isNotEmpty);
    },
  );

  testWidgets(
    'Dual-pass workbench UI shows Pass 2 preset picker & Pass 1/2 draft switcher without overflow, plus Bot Gateway settings',
    (tester) async {
      HttpOverrides.global = _LocalHttp();
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() => HttpOverrides.global = null);

      final dir = Directory.systemTemp.createTempSync('penna-dp-bot-');
      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      addTearDown(() async {
        await server.close();
        try {
          await dir.delete(recursive: true);
        } on FileSystemException catch (e) {
          if (!Platform.isWindows || e.osError?.errorCode != 32) rethrow;
        }
      });

      final store = ComfyUIWorkbenchStore(dir, defaultServerUrl: server.url);
      Future<void> until(bool Function() cond) async {
        final deadline = DateTime.now().add(const Duration(seconds: 12));
        while (!cond() && DateTime.now().isBefore(deadline)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 25));
        }
        expect(cond(), isTrue);
      }

      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('zh')),
      );
      await until(() => find.byType(PromptPane).evaluate().isNotEmpty);

      // Initially dual-pass is off: only Pass 1 preset picker is visible; Pass 1/2 draft tabs hidden
      expect(
        find.byKey(const ValueKey('penna-p1-preset-picker')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('penna-p2-preset-picker')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('penna-pass-tab-1')),
        findsNothing,
      );

      // Open left Generation drawer & enable Dual Pass
      await tester.tap(
        find.byKey(const ValueKey('workbench-open-generation-tab')),
      );
      await tester.pumpAndSettle();

      final dpToggle = find.byKey(const ValueKey('workbench-dual-pass-toggle'));
      await tester.ensureVisible(dpToggle);
      await tester.tap(dpToggle);
      await tester.pumpAndSettle();

      // Now ChatHeader displays Pass 2 Preset picker next to Pass 1 picker, sharing presets
      expect(
        find.byKey(const ValueKey('penna-p2-preset-picker')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('penna-pass-tab-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('penna-pass-tab-2')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('penna-same-prompts-toggle')),
        findsOneWidget,
      );

      // Switch to Pass 2 editing in PromptPane and toggle "同提示词"
      await tester.tap(find.byKey(const ValueKey('penna-pass-tab-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('penna-same-prompts-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('penna-same-prompts-toggle')));
      await tester.pumpAndSettle();

      // Open Thinking picker and select "off" ("关闭")
      final thinkBtn = find.byKey(const ValueKey('penna-thinking-button'));
      expect(thinkBtn, findsOneWidget);
      await tester.tap(thinkBtn);
      await tester.pump(const Duration(milliseconds: 220));
      final offOpt = find.byKey(const ValueKey('penna-thinking-option-off'));
      expect(offOpt, findsOneWidget);
      await tester.tap(offOpt);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tap(thinkBtn);
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.descendant(
          of: thinkBtn,
          matching: find.byIcon(Icons.psychology_alt_outlined),
        ),
        findsOneWidget,
      );
      expect(
        find.text('思考:关闭').evaluate().isNotEmpty ||
            find.byTooltip('思考:关闭').evaluate().isNotEmpty ||
            find.text('Thinking: Off').evaluate().isNotEmpty ||
            find.byTooltip('Thinking: Off').evaluate().isNotEmpty,
        isTrue,
      );

      // Open Settings -> L.Y.工作台与Agent & QQ Bot 网关
      await tester.tap(find.byKey(const ValueKey('workbench-settings')));
      await tester.pumpAndSettle();
      expect(find.text('L.Y.工作台与Agent'), findsOneWidget);
      final botNav = find.byKey(const ValueKey('workbench-settings-bot-gateway'));
      expect(botNav, findsOneWidget);
      await tester.ensureVisible(botNav);
      await tester.tap(botNav);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('workbench-bot-gateway-toggle')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workbench-bot-regen-token')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workbench-bot-allow-reverse')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workbench-bot-allow-save')),
        findsOneWidget,
      );

      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
    },
  );
}
