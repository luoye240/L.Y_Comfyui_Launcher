import 'dart:io';

import '../../data/models/settings/proxy_settings.dart';

class ComfyUIWorkbenchPreferences {
  const ComfyUIWorkbenchPreferences({
    this.enterSends = true,
    this.agentMaxRequests = 32,
    this.agentThinking = false,
    this.agentOnlineLookup = true,
    this.avoidDuplicateSave = true,
    this.comfyOutputDirectory,
    this.proxy = const ProxySettings(enabled: false),
    this.botGatewayEnabled = false,
    this.botSendOriginal = false,
    this.botGatewayPort = 17865,
    this.botGatewayToken = '',
    this.botMaxWidth = 2048,
    this.botMaxHeight = 2048,
    this.botMaxQueue = 5,
    this.botAllowReverse = true,
    this.botAllowSavePrompt = true,
    this.botBroadcastEnabled = false,
    this.botBroadcastUrl = 'http://127.0.0.1:17866/api/v1/bot/broadcast',
    this.botBroadcastReuseGatewayToken = true,
    this.botBroadcastToken = '',
    this.botBroadcastIncludePrompt = false,
    this.editorOpen = false,
    this.loraFavoriteIds = const [],
    this.loraPickerFolder,
    this.loraPickerSortLatest = false,
    this.loraPickerExpanded = const [],
    this.loraPickerWidth = 820,
    this.loraPickerHeight = 610,
    this.promptBlockCardSize = 154,
  });

  final bool enterSends;
  final int agentMaxRequests;
  final bool agentThinking;
  final bool agentOnlineLookup;
  final bool avoidDuplicateSave;
  final String? comfyOutputDirectory;
  final ProxySettings proxy;
  final bool botGatewayEnabled;
  final bool botSendOriginal;
  final int botGatewayPort;
  final String botGatewayToken;
  final int botMaxWidth;
  final int botMaxHeight;
  final int botMaxQueue;
  final bool botAllowReverse;
  final bool botAllowSavePrompt;
  final bool botBroadcastEnabled;
  final String botBroadcastUrl;
  final bool botBroadcastReuseGatewayToken;
  final String botBroadcastToken;
  final bool botBroadcastIncludePrompt;
  final bool editorOpen;
  final List<String> loraFavoriteIds;
  final String? loraPickerFolder;
  final bool loraPickerSortLatest;
  final List<String> loraPickerExpanded;
  final double loraPickerWidth;
  final double loraPickerHeight;
  final double promptBlockCardSize;

  factory ComfyUIWorkbenchPreferences.fromJson(
    Map<String, dynamic>? data,
  ) => ComfyUIWorkbenchPreferences(
    enterSends: data?['enter_sends'] != false,
    agentMaxRequests: switch (data?['max_requests']) {
      final int count => count.clamp(1, 200),
      _ => 32,
    },
    agentThinking: data?['agent_thinking'] == true,
    agentOnlineLookup: data?['agent_online_lookup'] != false,
    avoidDuplicateSave: data?['avoid_duplicate_save'] != false,
    comfyOutputDirectory:
        data?['comfy_output_directory'] is String &&
            (data!['comfy_output_directory'] as String).trim().isNotEmpty
        ? (data['comfy_output_directory'] as String).trim()
        : null,
    proxy: ProxySettings(
      enabled: data?['proxy_enabled'] == true,
      mode: data?['proxy_mode'] == 'manual' ? ProxyMode.manual : ProxyMode.auto,
      manualHost: data?['proxy_host'] is String
          ? data!['proxy_host'] as String
          : null,
      manualPort: switch (data?['proxy_port']) {
        final int port when port > 0 && port <= 65535 => port,
        _ => null,
      },
    ),
    botGatewayEnabled: data?['bot_gateway_enabled'] == true,
    botSendOriginal: data?['bot_send_original'] == true,
    botGatewayPort: switch (data?['bot_gateway_port']) {
      final int port when port >= 1024 && port <= 65535 => port,
      _ => 17865,
    },
    botGatewayToken: data?['bot_gateway_token'] is String
        ? (data!['bot_gateway_token'] as String).trim()
        : '',
    botMaxWidth: switch (data?['bot_max_width']) {
      final int v when v >= 256 && v <= 4096 => v,
      _ => 2048,
    },
    botMaxHeight: switch (data?['bot_max_height']) {
      final int v when v >= 256 && v <= 4096 => v,
      _ => 2048,
    },
    botMaxQueue: switch (data?['bot_max_queue']) {
      final int v when v >= 1 && v <= 20 => v,
      _ => 5,
    },
    botAllowReverse: data?['bot_allow_reverse'] != false,
    botAllowSavePrompt: data?['bot_allow_save_prompt'] != false,
    botBroadcastEnabled: data?['bot_broadcast_enabled'] == true,
    botBroadcastUrl: switch (data?['bot_broadcast_url']) {
      final String url when url.trim().isNotEmpty => url.trim(),
      _ => 'http://127.0.0.1:17866/api/v1/bot/broadcast',
    },
    botBroadcastReuseGatewayToken:
        data?['bot_broadcast_reuse_gateway_token'] != false,
    botBroadcastToken: data?['bot_broadcast_token'] is String
        ? (data!['bot_broadcast_token'] as String).trim()
        : '',
    botBroadcastIncludePrompt: data?['bot_broadcast_include_prompt'] == true,
    editorOpen: data?['editor_open'] == true,
    loraFavoriteIds: (data?['lora_favorite_ids'] as List? ?? const [])
        .whereType<String>()
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList(growable: false),
    loraPickerFolder:
        data?['lora_picker_folder'] is String &&
            (data!['lora_picker_folder'] as String).trim().isNotEmpty
        ? (data['lora_picker_folder'] as String).trim()
        : null,
    loraPickerSortLatest: data?['lora_picker_sort_latest'] == true,
    loraPickerExpanded: (data?['lora_picker_expanded'] as List? ?? const [])
        .whereType<String>()
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList(growable: false),
    loraPickerWidth: switch (data?['lora_picker_width']) {
      final num v when v.isFinite => v.toDouble().clamp(540.0, 1600.0),
      _ => 820.0,
    },
    loraPickerHeight: switch (data?['lora_picker_height']) {
      final num v when v.isFinite => v.toDouble().clamp(400.0, 1200.0),
      _ => 610.0,
    },
    promptBlockCardSize: switch (data?['prompt_block_card_size']) {
      final num v when v.isFinite => v.toDouble().clamp(112.0, 260.0),
      _ => 154.0,
    },
  );

  Map<String, Object?> toJson() => {
    'enter_sends': enterSends,
    'max_requests': agentMaxRequests,
    'agent_thinking': agentThinking,
    'agent_online_lookup': agentOnlineLookup,
    'avoid_duplicate_save': avoidDuplicateSave,
    if (comfyOutputDirectory case final dir?) 'comfy_output_directory': dir,
    'proxy_enabled': proxy.enabled,
    'proxy_mode': proxy.mode.name,
    'proxy_host': proxy.manualHost,
    'proxy_port': proxy.manualPort,
    'bot_gateway_enabled': botGatewayEnabled,
    'bot_send_original': botSendOriginal,
    'bot_gateway_port': botGatewayPort,
    'bot_gateway_token': botGatewayToken,
    'bot_max_width': botMaxWidth,
    'bot_max_height': botMaxHeight,
    'bot_max_queue': botMaxQueue,
    'bot_allow_reverse': botAllowReverse,
    'bot_allow_save_prompt': botAllowSavePrompt,
    'bot_broadcast_enabled': botBroadcastEnabled,
    'bot_broadcast_url': botBroadcastUrl,
    'bot_broadcast_reuse_gateway_token': botBroadcastReuseGatewayToken,
    'bot_broadcast_token': botBroadcastToken,
    'bot_broadcast_include_prompt': botBroadcastIncludePrompt,
    'editor_open': editorOpen,
    if (loraFavoriteIds.isNotEmpty) 'lora_favorite_ids': loraFavoriteIds,
    if (loraPickerFolder case final folder?) 'lora_picker_folder': folder,
    'lora_picker_sort_latest': loraPickerSortLatest,
    if (loraPickerExpanded.isNotEmpty)
      'lora_picker_expanded': loraPickerExpanded,
    'lora_picker_width': loraPickerWidth,
    'lora_picker_height': loraPickerHeight,
    'prompt_block_card_size': promptBlockCardSize,
  };

  ComfyUIWorkbenchPreferences copyWith({
    bool? botGatewayEnabled,
    bool? botSendOriginal,
    int? botGatewayPort,
    String? botGatewayToken,
    int? botMaxWidth,
    int? botMaxHeight,
    int? botMaxQueue,
    bool? botAllowReverse,
    bool? botAllowSavePrompt,
    bool? botBroadcastEnabled,
    String? botBroadcastUrl,
    bool? botBroadcastReuseGatewayToken,
    String? botBroadcastToken,
    bool? botBroadcastIncludePrompt,
    bool? editorOpen,
    List<String>? loraFavoriteIds,
    String? loraPickerFolder,
    bool clearLoraPickerFolder = false,
    bool? loraPickerSortLatest,
    List<String>? loraPickerExpanded,
    double? loraPickerWidth,
    double? loraPickerHeight,
    double? promptBlockCardSize,
  }) => ComfyUIWorkbenchPreferences.fromJson({
    ...toJson(),
    if (botGatewayEnabled != null) 'bot_gateway_enabled': botGatewayEnabled,
    if (botSendOriginal != null) 'bot_send_original': botSendOriginal,
    if (botGatewayPort != null) 'bot_gateway_port': botGatewayPort,
    if (botGatewayToken != null) 'bot_gateway_token': botGatewayToken,
    if (botMaxWidth != null) 'bot_max_width': botMaxWidth,
    if (botMaxHeight != null) 'bot_max_height': botMaxHeight,
    if (botMaxQueue != null) 'bot_max_queue': botMaxQueue,
    if (botAllowReverse != null) 'bot_allow_reverse': botAllowReverse,
    if (botAllowSavePrompt != null) 'bot_allow_save_prompt': botAllowSavePrompt,
    if (botBroadcastEnabled != null)
      'bot_broadcast_enabled': botBroadcastEnabled,
    if (botBroadcastUrl != null) 'bot_broadcast_url': botBroadcastUrl,
    if (botBroadcastReuseGatewayToken != null)
      'bot_broadcast_reuse_gateway_token': botBroadcastReuseGatewayToken,
    if (botBroadcastToken != null) 'bot_broadcast_token': botBroadcastToken,
    if (botBroadcastIncludePrompt != null)
      'bot_broadcast_include_prompt': botBroadcastIncludePrompt,
    if (editorOpen != null) 'editor_open': editorOpen,
    if (loraFavoriteIds != null) 'lora_favorite_ids': loraFavoriteIds,
    if (clearLoraPickerFolder)
      'lora_picker_folder': null
    else if (loraPickerFolder != null)
      'lora_picker_folder': loraPickerFolder,
    if (loraPickerSortLatest != null)
      'lora_picker_sort_latest': loraPickerSortLatest,
    if (loraPickerExpanded != null) 'lora_picker_expanded': loraPickerExpanded,
    if (loraPickerWidth != null) 'lora_picker_width': loraPickerWidth,
    if (loraPickerHeight != null) 'lora_picker_height': loraPickerHeight,
    if (promptBlockCardSize != null)
      'prompt_block_card_size': promptBlockCardSize,
  });

  String? proxyAddress(String? system) {
    if (!proxy.enabled) return null;
    if (proxy.mode == ProxyMode.auto) return system;
    final raw = proxy.manualHost?.trim();
    final port = proxy.manualPort;
    if (raw == null ||
        raw.isEmpty ||
        port == null ||
        port < 1 ||
        port > 65535) {
      return null;
    }
    final host = raw.startsWith('[') && raw.endsWith(']')
        ? raw.substring(1, raw.length - 1)
        : raw;
    final ip = InternetAddress.tryParse(host);
    if (ip?.type == InternetAddressType.IPv6) return '[$host]:$port';
    return RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(host) ? '$host:$port' : null;
  }
}

/// Isolated from the W.O.F process. Direct routes keep ComfyUI on the selected
/// machine and keep loopback health checks out of a configured proxy.
class ComfyUIWorkbenchHttpOverrides extends HttpOverrides {
  String? address;
  String? comfyUIHost;

  bool isDirect(Uri uri) =>
      uri.host.toLowerCase() == comfyUIHost ||
      uri.host.toLowerCase() == 'localhost' ||
      InternetAddress.tryParse(uri.host)?.isLoopback == true;

  String forUri(Uri uri) {
    final proxy = address;
    return proxy == null || isDirect(uri) ? 'DIRECT' : 'PROXY $proxy';
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..findProxy = forUri;
}
