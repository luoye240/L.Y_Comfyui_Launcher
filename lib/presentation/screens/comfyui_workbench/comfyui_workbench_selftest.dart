import 'dart:async';
import 'dart:io';

import '../../../core/comfyui/comfyui.dart';
import '../../../core/comfyui/comfyui_agent_draft.dart';
import '../../../core/nai_agent/agent_tool.dart';
import '../../../data/services/comfyui_agent_model_store.dart';
import '../../../data/services/comfyui_chat_store.dart';
import '../../../data/services/comfyui_workbench_store.dart';
import 'comfyui_agent_lookup_tools.dart';
import 'comfyui_agent_session.dart';
import 'comfyui_workbench_agent.dart';

class ComfyUIWorkbenchSelfTestCaseResult {
  const ComfyUIWorkbenchSelfTestCaseResult({
    required this.name,
    required this.passed,
    required this.elapsedMs,
    required this.toolsCalled,
    required this.detail,
  });

  final String name;
  final bool passed;
  final int elapsedMs;
  final List<String> toolsCalled;
  final String detail;

  Map<String, Object?> toJson() => {
    'name': name,
    'passed': passed,
    'elapsed_ms': elapsedMs,
    'tools_called': toolsCalled,
    'detail': detail,
  };
}

class ComfyUIWorkbenchSelfTestReport {
  const ComfyUIWorkbenchSelfTestReport(this.cases);

  final List<ComfyUIWorkbenchSelfTestCaseResult> cases;
  bool get allPassed => cases.isNotEmpty && cases.every((c) => c.passed);

  Map<String, Object?> toJson() => {
    'all_passed': allPassed,
    'cases': [for (final item in cases) item.toJson()],
  };

  String formatSummary() {
    final buffer = StringBuffer(
      allPassed ? '自检全部通过 (${cases.length}/${cases.length})' : '自检存在失败项',
    );
    for (final item in cases) {
      final tools = item.toolsCalled.isEmpty
          ? '无工具'
          : item.toolsCalled.join(', ');
      buffer.write(
        '\n${item.passed ? "[PASS]" : "[FAIL]"} ${item.name} '
        '(${(item.elapsedMs / 1000).toStringAsFixed(1)}s, 工具: $tools): ${item.detail}',
      );
    }
    return buffer.toString();
  }
}

Future<ComfyUIWorkbenchSelfTestReport> runComfyUIWorkbenchSelfTest({
  required ComfyUIWorkbenchStore store,
  required ComfyUIAgentModelSettings settings,
  required String apiKey,
  String? proxyAddress,
  String? nodeExecutable,
  String? hostScript,
}) async {
  final preferences = await store.loadPreferences();
  final rawGlobal = await store.loadAgentInstructions();
  final globalInstructions = composeWorkbenchAgentInstructions(rawGlobal);
  final workbenchSettings = await store.load();
  final savedChats = await ComfyUIChatStore(store.directory).load();

  final preset =
      workbenchSettings.selectedPreset ??
      workbenchSettings.presets.firstOrNull ??
      ComfyUIWorkbenchPreset(
        id: 'selftest-default',
        name: 'Default',
        revision: 1,
        parameters: ComfyUITextToImageParameters(
          anima: const ComfyUIAnimaModels(
            diffusionModel: 'anima_baseV10.safetensors',
            textEncoder: 'qwen_3_06b_base.safetensors',
            vae: 'qwen_image_vae.safetensors',
          ),
          positive: '',
          negative: '',
          seed: 42,
          width: 832,
          height: 1216,
        ),
        randomSeed: true,
      );
  final configuration = ComfyUIAgentConfiguration(
    serverUrl: workbenchSettings.serverUrl,
    presetId: preset.id,
    presetName: preset.name,
    parameters: preset.parameters,
    randomSeed: preset.randomSeed,
    missingLoras: const [],
  );

  final existingTurns = <({bool user, String text})>[];
  final candidateChat = savedChats.chats
      .where((chat) => chat.lines.any((line) => (line.text ?? '').trim().isNotEmpty))
      .firstOrNull;
  if (candidateChat != null) {
    var remaining = 12000;
    for (final line in candidateChat.lines.reversed) {
      final text = line.text;
      if (text == null || text.trim().isEmpty) continue;
      if (text.length > remaining) break;
      existingTurns.add((user: line.user, text: text));
      remaining -= text.length;
    }
  }
  final orderedExistingTurns = existingTurns.isNotEmpty
      ? existingTurns.reversed.toList()
      : const [
          (user: true, text: '上一轮：帮我记住我要看终末地角色资料。'),
          (user: false, text: '好的，已记录，请继续说明需求。'),
        ];

  final tempRoot = Directory.systemTemp.createTempSync('comfy-agent-selftest-');
  final direct = [
    'localhost',
    '127.0.0.1',
    '::1',
    if (Uri.tryParse(workbenchSettings.serverUrl)?.host case final host?
        when host.isNotEmpty)
      host,
  ].join(',');
  final environment = <String, String>{
    'NODE_USE_ENV_PROXY': proxyAddress == null ? '0' : '1',
    'NO_PROXY': direct,
    'no_proxy': direct,
    'HTTP_PROXY': proxyAddress == null ? '' : 'http://$proxyAddress',
    'http_proxy': proxyAddress == null ? '' : 'http://$proxyAddress',
    'HTTPS_PROXY': proxyAddress == null ? '' : 'http://$proxyAddress',
    'https_proxy': proxyAddress == null ? '' : 'http://$proxyAddress',
  };

  var alive = true;
  final lookupTools = ComfyUIAgentLookupTools(
    isAlive: () => alive,
    allowsImages: () => settings.supportsVision,
  );

  Future<ComfyUIWorkbenchSelfTestCaseResult> runCase({
    required String name,
    required String prompt,
    List<({bool user, String text})> previousTurns = const [],
    required bool expectDraft,
    bool requireWebSearch = false,
  }) async {
    final sw = Stopwatch()..start();
    final toolsCalled = <String>[];
    ({String positive, String negative})? proposal;
    ComfyUIAgentSession? session;
    try {
      session = await ComfyUIAgentSession.start(
        tempRoot,
        settings,
        apiKey,
        (toolName, input, cancellation) async {
          toolsCalled.add(toolName);
          switch (toolName) {
            case 'comfyui_generation_settings':
              return naiAgentTextResult(configuration.description);
            case 'comfyui_prepare_draft':
              final positive = input['positive'];
              final negative = input['negative'];
              if (positive is! String ||
                  positive.trim().isEmpty ||
                  negative is! String) {
                throw const NaiAgentToolError(
                  'invalid_draft',
                  'Invalid draft payload',
                );
              }
              proposal = (positive: positive, negative: negative);
              return naiAgentTextResult({'state': 'awaiting_user_review'});
            case 'comfyui_task_status':
              return naiAgentTextResult({'status': 'no_task'});
            default:
              if (preferences.agentOnlineLookup &&
                  lookupTools.handles(toolName)) {
                return lookupTools.execute(toolName, input, cancellation);
              }
              throw const NaiAgentToolError(
                'unknown_tool',
                'Unsupported tool',
              );
          }
        },
        node: nodeExecutable,
        host: hostScript,
        maxRequests: preferences.agentMaxRequests,
        thinkingEnabled: preferences.agentThinking,
        extraToolNames: preferences.agentOnlineLookup
            ? ComfyUIAgentSession.defaultLookupToolNames
            : const [],
        environment: environment,
      );
      final reply = await session.promptReply(
        prompt,
        globalInstructions: globalInstructions,
        previousTurns: previousTurns,
      );
      sw.stop();
      if (expectDraft) {
        final ok = proposal != null && proposal!.positive.trim().isNotEmpty;
        return ComfyUIWorkbenchSelfTestCaseResult(
          name: name,
          passed: ok,
          elapsedMs: sw.elapsedMilliseconds,
          toolsCalled: toolsCalled,
          detail: ok
              ? '已生成草稿 (positive=${proposal!.positive.length}字)'
              : '未生成绘画草稿 (text=${reply.text.length}字)',
        );
      }
      final noDraft = proposal == null;
      final hasText = reply.text.trim().isNotEmpty;
      final usedWeb =
          !requireWebSearch ||
          toolsCalled.any((t) => t == 'web_search' || t == 'web_fetch');
      final ok = noDraft && hasText && usedWeb;
      final preview = reply.text
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final shortPreview =
          preview.length > 60 ? '${preview.substring(0, 60)}...' : preview;
      return ComfyUIWorkbenchSelfTestCaseResult(
        name: name,
        passed: ok,
        elapsedMs: sw.elapsedMilliseconds,
        toolsCalled: toolsCalled,
        detail: !noDraft
            ? '错误提交了绘画草稿'
            : !hasText
            ? '模型返回正文为空'
            : !usedWeb
            ? '未触发 web_search/web_fetch'
            : '回复 ${reply.text.length}字: $shortPreview',
      );
    } catch (error) {
      sw.stop();
      return ComfyUIWorkbenchSelfTestCaseResult(
        name: name,
        passed: false,
        elapsedMs: sw.elapsedMilliseconds,
        toolsCalled: toolsCalled,
        detail: error.toString(),
      );
    } finally {
      await session?.close(force: true);
    }
  }

  try {
    final results = <ComfyUIWorkbenchSelfTestCaseResult>[];
    results.add(
      await runCase(
        name: '1. 新开对话（联网搜索+不绘画）',
        prompt: '你联网搜一下明日方舟终末地的祀长什么样子，把中文提示词发给我，先不要绘画',
        expectDraft: false,
        requireWebSearch: preferences.agentOnlineLookup,
      ),
    );
    results.add(
      await runCase(
        name: '2. 已有对话（多轮上下文续聊）',
        prompt: '用一句话总结刚才的上下文，先不要绘画',
        previousTurns: orderedExistingTurns,
        expectDraft: false,
      ),
    );
    results.add(
      await runCase(
        name: '3. 原功能绘画请求（生成提示词草稿）',
        prompt: '生成一张明日方舟小刻喝水',
        expectDraft: true,
      ),
    );
    return ComfyUIWorkbenchSelfTestReport(results);
  } finally {
    alive = false;
    await lookupTools.dispose();
    try {
      tempRoot.deleteSync(recursive: true);
    } catch (_) {}
  }
}
