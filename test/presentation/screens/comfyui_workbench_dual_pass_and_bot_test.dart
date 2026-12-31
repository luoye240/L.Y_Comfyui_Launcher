import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:image/image.dart' as raster;
import 'package:nai_launcher/data/services/comfyui_combo_share.dart';
import 'package:nai_launcher/core/comfyui/comfyui_lora_fingerprint.dart';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/core/comfyui/comfyui_text_to_image.dart';
import 'package:nai_launcher/data/services/comfyui_lora_combo.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_preferences.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/l10n/app_localizations.dart';
import 'package:nai_launcher/penna/core/harness/draft_block.dart';
import 'package:nai_launcher/penna/core/harness/providers/openai_provider.dart';
import 'package:nai_launcher/penna/data/models/app_config.dart';
import 'package:nai_launcher/penna/ui/features/studio/prompt_pane.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench_bot_server.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench_image_menu.dart';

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

Uint8List _taggedPng() {
  final image = raster.Image(width: 3, height: 2, numChannels: 4)
    ..setPixelRgba(1, 0, 10, 50, 70, 120)
    ..textData = {'prompt': 'secret-tag', 'workflow': 'secret-graph'};
  return raster.encodePng(image);
}

void _checkPixels(Uint8List bytes) {
  final src = raster.decodePng(_taggedPng())!;
  expect(src.textData?['prompt'], 'secret-tag');
  final clean = raster.decodePng(bytes)!;
  expect(clean.toUint8List(), src.toUint8List());
  expect([clean.width, clean.height], [3, 2]);
  final view = ByteData.sublistView(bytes);
  for (var i = 8; i < bytes.length; i += 12 + view.getUint32(i)) {
    expect(
      ascii.decode(bytes.sublist(i + 4, i + 8)),
      isIn(['IHDR', 'IDAT', 'IEND']),
    );
  }
}

void main() {
  test('bot original is opt-in, persists and can be turned off', () {
    final prefs = ComfyUIWorkbenchPreferences.fromJson({});
    expect(prefs.botSendOriginal, isFalse);
    final restored = ComfyUIWorkbenchPreferences.fromJson(
      prefs.copyWith(botSendOriginal: true).toJson(),
    );
    expect(restored.botSendOriginal, isTrue);
    expect(restored.copyWith(botSendOriginal: false).botSendOriginal, isFalse);
  });

  test(
    'share queries preserve order, special names and weights without local paths',
    () {
      final hash = 'ab' * 32;
      final index = ComfyUILoraFingerprintIndex({
        hash: ComfyUILoraFingerprintRecord(
          sha256: hash,
          currentPath: 'folder/柔 光&+1.safetensors',
        ),
      });
      final share = ComboShare(
        ComfyUILoraCombo(
          id: '1',
          name: 'example',
          loras: [
            const ComfyUILora(
              name: r'folder\柔 光&+1.safetensors',
              modelStrength: -0.125,
              clipStrength: 0,
            ),
            const ComfyUILora(
              name: 'another/model.safetensors',
              active: false,
              sha256: 'abcdef0123456789',
            ),
            ComfyUILora(name: 'duplicate', sha256: hash),
          ],
        ),
        index,
      );
      final rows = share
          .text()
          .split('\n')
          .map((s) => Uri.splitQueryString(s))
          .toList();
      expect(rows.length, 3);
      expect(rows.first, {
        'name': '柔 光&+1.safetensors',
        'sha256': hash,
        'model': '-0.125',
        'clip': '0.0',
      });
      expect(rows[1]['sha256'], '');
      expect(rows.last['sha256'], hash);
      expect(share.missing, [2]);
      expect(
        share.text(encoded: false),
        startsWith('name=柔 光&+1.safetensors&'),
      );
      expect(share.text(), isNot(contains('folder')));
    },
  );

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
    final offCfg = AppConfig.fromJson(cfg.copyWith(thinking: 'off').toJson());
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

    // Unwrapped draft fallback: model omitted <draft>...</draft> around sections
    const unwrappedReply = '''
说明：按要求调整了年龄并去掉多余暗示。

【主体与动作】 a slender twenty-year-old woman standing in a doorway, delicate face, pale cream dress
〔译〕 一个清瘦的二十岁成年女性站在门内，面容精致，穿着浅米色连衣裙
【场景与环境】 a narrow alleyway in the 1990s, damp brick walls, warm bulb light inside
〔译〕 九十年代的窄巷，潮湿的砖墙，室内温暖灯泡光

需要继续调整随时告诉我。
''';
    final recovered = splitDrafts(unwrappedReply);
    expect(recovered.drafts.length, 1);
    expect(recovered.drafts.single.complete, isTrue);
    expect(recovered.drafts.single.sections.length, 2);
    expect(recovered.drafts.single.sections[0].label, '主体与动作');
    expect(recovered.drafts.single.sections[1].label, '场景与环境');
    expect(recovered.prose, contains('说明：按要求调整了年龄'));
    expect(recovered.prose, contains('需要继续调整随时告诉我。'));

    // Ordinary Chinese prose with 【】 heading (no 〔译〕, <2 English sections) is NOT treated as a draft
    final normalProse = splitDrafts('【分析】这张图目前光影和构图都不错，建议继续细化服装材质。');
    expect(normalProse.drafts, isEmpty);

    // Options replies are never mistaken for drafts
    final optsReply = splitDrafts('【提示】请先确认：\n<options>\nA\nB\n</options>');
    expect(optsReply.drafts, isEmpty);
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
        ..writeAsBytesSync(_taggedPng());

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

      var original = false;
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
          sizePresets: () => const [(label: '竖图', width: 832, height: 1216)],
          listWorkflows: () => const [
            (
              key: 'wf-1@1',
              id: 'wf-1',
              name: 'MOSS 主工作流',
              version: '1',
              usesDiffusionModels: true,
              slots: ['positive', 'width', 'height'],
              loraNodes: ['72'],
              isCurrentPass1: true,
              isCurrentPass2: false,
              remembered: {'width': 1024, 'height': 1536, 'loras_count': 2},
            ),
            (
              key: 'wf-2@1',
              id: 'wf-2',
              name: '二采精绘工作流',
              version: '1',
              usesDiffusionModels: true,
              slots: ['positive', 'steps'],
              loraNodes: ['12'],
              isCurrentPass1: false,
              isCurrentPass2: false,
              remembered: null,
            ),
          ],
          loadLoraCombos: () async => const [comboA],
          savePrompt:
              ({required title, required text, String category = 'QQBot'}) {
                savedPrompts.add((
                  title: title,
                  text: text,
                  category: category,
                ));
                return 'prompt-1';
              },
          reversePrompt:
              ({
                required mode,
                required bytes,
                required filename,
                String? model,
              }) async {
                reverseCalls.add((
                  mode: mode,
                  filename: filename,
                  model: model,
                ));
                return (
                  text: '1girl, beach ($mode)',
                  model: 'wd14',
                  error: null,
                );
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
        sendOriginal: () => original,
        copyLifetime: const Duration(seconds: 2),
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
      final health = await _httpJson(
        'GET',
        Uri.parse('$baseUrl/api/v1/health'),
      );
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
      final reply = imgs.first as Map;
      expect(reply['path'], isNot(sampleImg.path));
      final pixels = base64Decode(reply['base64'] as String);
      _checkPixels(pixels);
      expect(await File(reply['path'] as String).readAsBytes(), pixels);
      expect(await sampleImg.readAsBytes(), _taggedPng());

      final jobCheck = await _httpJson(
        'GET',
        Uri.parse('$baseUrl/api/v1/jobs/job-1?include_base64=1'),
        token: token,
      );
      expect(jobCheck.status, 200);
      expect((jobCheck.body['data'] as Map)['status'], 'completed');
      final polled =
          ((jobCheck.body['data'] as Map)['images'] as List).first as Map;
      _checkPixels(base64Decode(polled['base64'] as String));
      expect(polled['path'], reply['path']);
      final copy = File(reply['path'] as String);
      final expiry = DateTime.now().add(const Duration(seconds: 6));
      while (await copy.exists() && DateTime.now().isBefore(expiry)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(await copy.exists(), isFalse);
      expect(await sampleImg.readAsBytes(), _taggedPng());
      original = true;
      final rawCheck = await _httpJson(
        'GET',
        Uri.parse('$baseUrl/api/v1/jobs/job-1?include_base64=1'),
        token: token,
      );
      final rawImage =
          ((rawCheck.body['data'] as Map)['images'] as List).first as Map;
      expect(rawImage['path'], sampleImg.path);
      expect(base64Decode(rawImage['base64'] as String), _taggedPng());
      original = false;
      expect(server.auditEntries, isNotEmpty);

      // 6. Full workflow catalog read & isolated per-request workflow switching
      final wfList = await _httpJson(
        'GET',
        Uri.parse('$baseUrl/api/v1/workflows'),
        token: token,
      );
      expect(wfList.status, 200);
      final wfData = wfList.body['data'] as Map<String, dynamic>;
      expect(wfData['active_pass1_key'], 'wf-1@1');
      expect((wfData['workflows'] as List).length, 2);

      final missingWf = await _httpJson(
        'POST',
        Uri.parse('$baseUrl/api/v1/settings'),
        token: token,
        payload: {'session_id': 's1', 'workflow_key': 'no-such-wf'},
      );
      expect(missingWf.status, 404);
      expect(missingWf.body['code'], 'WORKFLOW_NOT_FOUND');

      final genCustomWf = await _httpJson(
        'POST',
        Uri.parse('$baseUrl/api/v1/generate'),
        token: token,
        payload: {
          'session_id': 's2',
          'workflow_name': 'MOSS 主工作流',
          'pass2_workflow_key': 'wf-2@1',
          'dual_pass': true,
          'positive': 'custom workflow portrait',
        },
      );
      expect(genCustomWf.status, 200);
      expect(genRequests.last.workflowKey, 'wf-1@1');
      expect(genRequests.last.pass2WorkflowKey, 'wf-2@1');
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
      expect(find.byKey(const ValueKey('penna-pass-tab-1')), findsNothing);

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
      expect(find.byKey(const ValueKey('penna-pass-tab-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('penna-pass-tab-2')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('penna-same-prompts-toggle')),
        findsOneWidget,
      );

      final vm = tester.widget<PromptPane>(find.byType(PromptPane)).vm;
      final submit = vm.onNegativeDrafts!;
      expect(
        await submit({
          1: ['fog'],
          2: ['blur'],
        }),
        isTrue,
      );
      await tester.pumpAndSettle();
      String negativeText() => tester
          .widget<TextField>(
            find.byKey(
              const ValueKey('workbench-negative'),
              skipOffstage: false,
            ),
          )
          .controller!
          .text;
      expect(negativeText(), 'fog');
      expect(
        await submit({
          1: ['noise', 'other'],
        }),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(find.byType(SimpleDialog), findsNothing);
      expect(negativeText(), 'noise');
      expect(
        await submit({
          1: ['  '],
        }),
        isTrue,
      );
      expect(negativeText(), 'noise');

      // Switch to Pass 2 editing in PromptPane and toggle "同提示词"
      await tester.tap(find.byKey(const ValueKey('penna-pass-tab-2')));
      await tester.pumpAndSettle();
      expect(negativeText(), 'blur');
      expect(
        await submit({
          2: ['grain'],
        }),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(find.byType(SimpleDialog), findsNothing);
      expect(negativeText(), 'grain');
      await tester.tap(find.byKey(const ValueKey('penna-pass-tab-1')));
      await tester.pumpAndSettle();
      expect(negativeText(), 'noise');
      await tester.tap(find.byKey(const ValueKey('penna-pass-tab-2')));
      await tester.pumpAndSettle();
      expect(negativeText(), 'grain');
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
      final botNav = find.byKey(
        const ValueKey('workbench-settings-bot-gateway'),
      );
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
      final originalToggle = find.byKey(
        const ValueKey('workbench-bot-send-original'),
      );
      await tester.ensureVisible(originalToggle);
      await tester.tap(originalToggle);
      await tester.pumpAndSettle();
      expect(find.textContaining('均发送原文件'), findsOneWidget);
      final broadcastToggle = find.byKey(
        const ValueKey('workbench-bot-broadcast-toggle'),
      );
      await tester.ensureVisible(broadcastToggle);
      expect(broadcastToggle, findsOneWidget);
      expect(
        find.byKey(const ValueKey('workbench-bot-broadcast-url')),
        findsOneWidget,
      );
      await tester.tap(broadcastToggle);
      await tester.pumpAndSettle();
      var enabledSaved = false;
      final deadline = DateTime.now().add(const Duration(seconds: 4));
      while (!enabledSaved && DateTime.now().isBefore(deadline)) {
        enabledSaved =
            (await tester.runAsync(
              store.loadPreferences,
            ))?.botBroadcastEnabled ==
            true;
        if (!enabledSaved) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 25));
        }
      }
      expect(enabledSaved, isTrue);
      expect(
        (await tester.runAsync(store.loadPreferences))?.botSendOriginal,
        isTrue,
      );

      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
    },
  );

  testWidgets(
    'Workbench generation draft persists dual pass and width even with empty numeric fields, and restores workflow_memory',
    (tester) async {
      HttpOverrides.global = _LocalHttp();
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() => HttpOverrides.global = null);

      final dir = Directory.systemTemp.createTempSync('penna-draft-mem-');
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

      final firstKey = GlobalKey<ComfyUIWorkbenchState>();
      // Session 1: open left drawer, turn on Dual Pass, set width=832 and leave height='' temporarily
      await tester.pumpWidget(
        ComfyUIWorkbenchApp(
          store: store,
          workbenchKey: firstKey,
          locale: const Locale('zh'),
        ),
      );
      await until(() => find.byType(PromptPane).evaluate().isNotEmpty);

      await tester.tap(
        find.byKey(const ValueKey('workbench-open-generation-tab')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final dpToggle = find.byKey(const ValueKey('workbench-dual-pass-toggle'));
      await tester.ensureVisible(dpToggle);
      await tester.tap(dpToggle);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('workbench-width')),
          matching: find.byType(TextField),
        ),
        '832',
      );
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('workbench-height')),
          matching: find.byType(TextField),
        ),
        '',
      );
      await tester.pump();

      var stopped = false;
      firstKey.currentState!.stopTracking().then((_) => stopped = true);
      await until(() => stopped);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(seconds: 6));

      final saved = await tester.runAsync(store.loadGenerationDraft);
      expect(saved, isNotNull);
      expect(saved!['dual_pass_enabled'], isTrue);
      expect((saved['parameters'] as Map)['width'], 832);

      // Session 2: relaunch with same store and verify dual pass and width=832 are restored
      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('zh')),
      );
      await until(() => find.byType(PromptPane).evaluate().isNotEmpty);
      // The drawer was left open in session 1 and is restored with the draft.
      await until(
        () =>
            find.byKey(const ValueKey('workbench-width')).evaluate().isNotEmpty,
      );
      expect(
        find.byKey(const ValueKey('penna-p2-preset-picker')),
        findsOneWidget,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final restoredWidthField = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const ValueKey('workbench-width')),
          matching: find.byType(TextField),
        ),
      );
      expect(restoredWidthField.controller?.text, '832');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(seconds: 6));
    },
  );

  test(
    'ComfyUIWorkbenchPreferences persists botBroadcast fields and broadcastToAstrBot posts contract payload',
    () async {
      HttpOverrides.global = _LocalHttp();
      addTearDown(() => HttpOverrides.global = null);

      const prefs = ComfyUIWorkbenchPreferences();
      final updated = prefs.copyWith(
        botBroadcastEnabled: true,
        botBroadcastUrl: 'http://127.0.0.1:17999/api/v1/bot/broadcast',
        botBroadcastReuseGatewayToken: false,
        botBroadcastToken: 'custom-push-token',
        botBroadcastIncludePrompt: true,
      );
      final roundTrip = ComfyUIWorkbenchPreferences.fromJson(updated.toJson());
      expect(roundTrip.botBroadcastEnabled, isTrue);
      expect(
        roundTrip.botBroadcastUrl,
        'http://127.0.0.1:17999/api/v1/bot/broadcast',
      );
      expect(roundTrip.botBroadcastReuseGatewayToken, isFalse);
      expect(roundTrip.botBroadcastToken, 'custom-push-token');
      expect(roundTrip.botBroadcastIncludePrompt, isTrue);

      Map<String, dynamic>? receivedJson;
      String? receivedAuth;
      String? receivedMethod;
      String? receivedPath;

      final mockAstrBot = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => mockAstrBot.close(force: true));
      mockAstrBot.listen((req) async {
        receivedMethod = req.method;
        receivedPath = req.uri.path;
        receivedAuth = req.headers.value(HttpHeaders.authorizationHeader);
        final bodyText = await utf8.decodeStream(req);
        receivedJson = (jsonDecode(bodyText) as Map).cast<String, dynamic>();
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.contentType = ContentType.json;
        req.response.write(
          jsonEncode({
            'ok': true,
            'data': {
              'total': 3,
              'sent': 2,
              'failed': [
                {'group_id': '123456', 'reason': 'muted'},
              ],
            },
          }),
        );
        await req.response.close();
      });

      final botServer = WorkbenchBotServer(
        WorkbenchBotHost(
          comfyConnected: () => true,
          pass1WorkflowName: () => 'WF_Pass1',
          pass2WorkflowName: () => null,
          pass2Ready: () => false,
          defaultWidth: () => 832,
          defaultHeight: () => 1216,
          queuePending: () => 0,
          queueRunning: () => false,
          sizePresets: () => const [],
          listWorkflows: () => const [],
          loadLoraCombos: () async => const [],
          savePrompt:
              ({required title, required text, String category = 'QQBot'}) =>
                  'prompt-1',
          reversePrompt: null,
          submitGeneration: (_) =>
              (jobId: null, done: null, error: 'unused', statusCode: 500),
        ),
        sendOriginal: () => true,
      );
      addTearDown(botServer.dispose);

      final result = await botServer.broadcastToAstrBot(
        url: 'http://127.0.0.1:${mockAstrBot.port}/api/v1/bot/broadcast',
        token: 'push-secret-xyz',
        filePath: r'E:\fake\cat.png',
        bytes: const [1, 2, 3, 4],
        caption: '1girl, seaside breeze',
      );
      expect(result.ok, isTrue);
      expect(result.total, 3);
      expect(result.sent, 2);
      expect(result.failed, ['123456']);
      expect(receivedMethod, 'POST');
      expect(receivedPath, '/api/v1/bot/broadcast');
      expect(receivedAuth, 'Bearer push-secret-xyz');
      expect(receivedJson?['image_path'], r'E:\fake\cat.png');
      expect(receivedJson?['image_base64'], base64Encode(const [1, 2, 3, 4]));
      expect(receivedJson?['caption'], '1girl, seaside breeze');
      expect(receivedJson?['groups'], isEmpty);
      expect(botServer.auditEntries.first.status, 200);
      expect(botServer.auditEntries.first.path, '/api/v1/bot/broadcast');

      final badUrl = await botServer.broadcastToAstrBot(
        url: 'not-a-valid-url',
        token: '',
        bytes: const [1, 2, 3],
      );
      expect(badUrl.ok, isFalse);
      expect(badUrl.statusCode, 400);
    },
  );

  testWidgets(
    'showWorkbenchImageContextMenu renders and triggers 使用机器人发送至群聊 when enabled',
    (tester) async {
      var broadcastClicks = 0;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('zh'), Locale('en')],
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ElevatedButton(
                      key: const ValueKey('open-menu-disabled'),
                      onPressed: () => showWorkbenchImageContextMenu(
                        context,
                        globalPosition: const Offset(120, 120),
                        memoryBytes: Uint8List.fromList(const [1, 2, 3, 4]),
                      ),
                      child: const Text('Disabled'),
                    ),
                    ElevatedButton(
                      key: const ValueKey('open-menu-enabled'),
                      onPressed: () => showWorkbenchImageContextMenu(
                        context,
                        globalPosition: const Offset(120, 120),
                        memoryBytes: Uint8List.fromList(const [1, 2, 3, 4]),
                        onSendToBotGroups: () => broadcastClicks++,
                      ),
                      child: const Text('Enabled'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('open-menu-disabled')));
      await tester.pump();
      expect(find.text('使用机器人发送至群聊'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('open-menu-enabled')));
      await tester.pump();
      expect(find.text('使用机器人发送至群聊'), findsOneWidget);
      await tester.tap(find.text('使用机器人发送至群聊'));
      await tester.pump();
      expect(broadcastClicks, 1);
    },
  );

  test(
    'deriveGroupsUri, fetchAstrBotGroups, and targeted broadcast groups field work together',
    () async {
      expect(
        WorkbenchBotServer.deriveGroupsUri(
          'http://127.0.0.1:17866/api/v1/bot/broadcast',
        )?.toString(),
        'http://127.0.0.1:17866/api/v1/bot/groups',
      );
      expect(
        WorkbenchBotServer.deriveGroupsUri(
          'http://127.0.0.1:17866/custom/broadcast',
        )?.toString(),
        'http://127.0.0.1:17866/custom/groups',
      );
      expect(
        WorkbenchBotServer.deriveGroupsUri(
          'http://127.0.0.1:17866',
        )?.toString(),
        'http://127.0.0.1:17866/api/v1/bot/groups',
      );

      String? getAuth;
      Map<String, dynamic>? postedBody;
      final mockAstrBot = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() => mockAstrBot.close(force: true));
      mockAstrBot.listen((req) async {
        if (req.method == 'GET' && req.uri.path == '/api/v1/bot/groups') {
          getAuth = req.headers.value(HttpHeaders.authorizationHeader);
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode({
              'ok': true,
              'data': {
                'groups': [
                  {'group_id': '123456', 'name': '画图交流群'},
                  {'group_id': '987654', 'name': '测试小群'},
                  {'group_id': '123456', 'name': '重复项应去重'},
                ],
              },
            }),
          );
          await req.response.close();
          return;
        }
        if (req.method == 'POST' && req.uri.path == '/api/v1/bot/broadcast') {
          final body = await utf8.decodeStream(req);
          postedBody = (jsonDecode(body) as Map).cast<String, dynamic>();
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode({
              'ok': true,
              'data': {'total': 1, 'sent': 1, 'failed': []},
            }),
          );
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });

      final botServer = WorkbenchBotServer(
        WorkbenchBotHost(
          comfyConnected: () => true,
          pass1WorkflowName: () => 'WF_Pass1',
          pass2WorkflowName: () => null,
          pass2Ready: () => false,
          defaultWidth: () => 832,
          defaultHeight: () => 1216,
          queuePending: () => 0,
          queueRunning: () => false,
          sizePresets: () => const [],
          listWorkflows: () => const [],
          loadLoraCombos: () async => const [],
          savePrompt:
              ({required title, required text, String category = 'QQBot'}) =>
                  'prompt-1',
          reversePrompt: null,
          submitGeneration: (_) =>
              (jobId: null, done: null, error: 'unused', statusCode: 500),
        ),
      );
      addTearDown(botServer.dispose);

      final broadcastUrl =
          'http://127.0.0.1:${mockAstrBot.port}/api/v1/bot/broadcast';
      final groupsRes = await botServer.fetchAstrBotGroups(
        broadcastUrl: broadcastUrl,
        token: 'groups-token',
      );
      expect(groupsRes.ok, isTrue);
      expect(getAuth, 'Bearer groups-token');
      expect(groupsRes.groups.map((g) => g.groupId).toList(), [
        '123456',
        '987654',
      ]);
      expect(groupsRes.groups.first.displayName, '画图交流群 (123456)');
      expect(botServer.auditEntries.first.method, 'GET');
      expect(botServer.auditEntries.first.path, '/api/v1/bot/groups');

      final pushRes = await botServer.broadcastToAstrBot(
        url: broadcastUrl,
        token: 'groups-token',
        bytes: _taggedPng(),
        filePath: 'must-not-leak.png',
        groups: const ['987654', '987654', ''],
      );
      expect(pushRes.ok, isTrue);
      expect(postedBody?['groups'], ['987654']);
      expect(postedBody!.containsKey('image_path'), isFalse);
      _checkPixels(base64Decode(postedBody!['image_base64'] as String));
      postedBody = null;
      final failed = await botServer.broadcastToAstrBot(
        url: broadcastUrl,
        token: 'groups-token',
        bytes: const [7, 8, 9],
      );
      expect(failed.ok, isFalse);
      expect(postedBody, isNull);
    },
  );

  testWidgets(
    'showWorkbenchImageContextMenu cascades right-side group submenu and flips left near right edge',
    (tester) async {
      HttpOverrides.global = _LocalHttp();
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() => HttpOverrides.global = null);

      final mockAstrBot = await tester.runAsync(
        () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      );
      addTearDown(() async => mockAstrBot!.close(force: true));
      mockAstrBot!.listen((req) async {
        if (req.method == 'GET' && req.uri.path == '/api/v1/bot/groups') {
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode({
              'ok': true,
              'data': {
                'groups': [
                  {'group_id': '123456', 'name': '画图交流群'},
                  {'group_id': '987654', 'name': '测试小群'},
                ],
              },
            }),
          );
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });

      final botServer = WorkbenchBotServer(
        WorkbenchBotHost(
          comfyConnected: () => true,
          pass1WorkflowName: () => 'WF_Pass1',
          pass2WorkflowName: () => null,
          pass2Ready: () => false,
          defaultWidth: () => 832,
          defaultHeight: () => 1216,
          queuePending: () => 0,
          queueRunning: () => false,
          sizePresets: () => const [],
          listWorkflows: () => const [],
          loadLoraCombos: () async => const [],
          savePrompt:
              ({required title, required text, String category = 'QQBot'}) =>
                  'prompt-1',
          reversePrompt: null,
          submitGeneration: (_) =>
              (jobId: null, done: null, error: 'unused', statusCode: 500),
        ),
      );
      addTearDown(botServer.dispose);

      final dispatches = <({List<String> groups, bool includePrompt})>[];
      final url = 'http://127.0.0.1:${mockAstrBot.port}/api/v1/bot/broadcast';

      WorkbenchBotSubmenuConfig buildSubmenu() => WorkbenchBotSubmenuConfig(
        initialIncludePrompt: false,
        hasPromptText: true,
        loadGroups: () async {
          final res = await botServer.fetchAstrBotGroups(
            broadcastUrl: url,
            token: 'tok',
          );
          return (
            ok: res.ok,
            groups: [
              for (final g in res.groups) (groupId: g.groupId, name: g.name),
            ],
            error: res.error,
          );
        },
        onSend: (groups, includePrompt) =>
            dispatches.add((groups: groups, includePrompt: includePrompt)),
      );

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('zh'), Locale('en')],
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ElevatedButton(
                      key: const ValueKey('open-cascade-left'),
                      onPressed: () => showWorkbenchImageContextMenu(
                        context,
                        globalPosition: const Offset(200, 180),
                        memoryBytes: Uint8List.fromList(const [1, 2, 3, 4]),
                        promptText: '1girl',
                        botSubmenu: buildSubmenu(),
                      ),
                      child: const Text('Left'),
                    ),
                    ElevatedButton(
                      key: const ValueKey('open-cascade-right'),
                      onPressed: () => showWorkbenchImageContextMenu(
                        context,
                        globalPosition: const Offset(1220, 180),
                        memoryBytes: Uint8List.fromList(const [1, 2, 3, 4]),
                        promptText: '1girl',
                        botSubmenu: buildSubmenu(),
                      ),
                      child: const Text('Right'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      Future<void> until(bool Function() cond) async {
        final deadline = DateTime.now().add(const Duration(seconds: 6));
        while (!cond() && DateTime.now().isBefore(deadline)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 25));
        }
        expect(cond(), isTrue);
      }

      // Case 1: Opens cascading submenu on the RIGHT side & sends to all groups
      await tester.tap(find.byKey(const ValueKey('open-cascade-left')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('workbench-menu-bot-row')));
      await tester.pump();
      await until(() => find.text('画图交流群').evaluate().isNotEmpty);

      final mainRect1 = tester.getRect(
        find.byKey(const ValueKey('workbench-image-context-menu')),
      );
      final subRect1 = tester.getRect(
        find.byKey(const ValueKey('workbench-bot-submenu')),
      );
      expect(subRect1.left, greaterThan(mainRect1.right));

      await tester.tap(find.byKey(const ValueKey('workbench-bot-submenu-all')));
      await tester.pumpAndSettle();
      expect(dispatches.length, 1);
      expect(dispatches.last.groups, isEmpty);
      expect(dispatches.last.includePrompt, isFalse);

      // Case 2: Single-click specific group dispatches directly
      await tester.tap(find.byKey(const ValueKey('open-cascade-left')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('workbench-menu-bot-row')));
      await tester.pump();
      await until(() => find.text('画图交流群').evaluate().isNotEmpty);
      await tester.tap(
        find.byKey(const ValueKey('workbench-bot-submenu-group-123456')),
      );
      await tester.pumpAndSettle();
      expect(dispatches.length, 2);
      expect(dispatches.last.groups, ['123456']);

      // Case 3: Multi-select mode + include prompt + auto-flip to LEFT near right edge
      await tester.tap(find.byKey(const ValueKey('open-cascade-right')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('workbench-menu-bot-row')));
      await tester.pump();
      await until(() => find.text('画图交流群').evaluate().isNotEmpty);

      final mainRect2 = tester.getRect(
        find.byKey(const ValueKey('workbench-image-context-menu')),
      );
      final subRect2 = tester.getRect(
        find.byKey(const ValueKey('workbench-bot-submenu')),
      );
      expect(subRect2.right, lessThan(mainRect2.left));

      await tester.tap(
        find.byKey(const ValueKey('workbench-bot-submenu-multi-toggle')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('workbench-bot-submenu-group-123456')),
      );
      await tester.tap(
        find.byKey(const ValueKey('workbench-bot-submenu-group-987654')),
      );
      await tester.tap(
        find.byKey(const ValueKey('workbench-bot-submenu-include-prompt')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('workbench-bot-submenu-multi-send')),
      );
      await tester.pumpAndSettle();
      expect(dispatches.length, 3);
      expect(dispatches.last.groups, ['123456', '987654']);
      expect(dispatches.last.includePrompt, isTrue);
    },
  );
}
