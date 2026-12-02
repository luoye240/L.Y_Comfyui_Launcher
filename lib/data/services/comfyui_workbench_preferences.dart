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
  });

  final bool enterSends;
  final int agentMaxRequests;
  final bool agentThinking;
  final bool agentOnlineLookup;
  final bool avoidDuplicateSave;
  final String? comfyOutputDirectory;
  final ProxySettings proxy;

  factory ComfyUIWorkbenchPreferences.fromJson(Map<String, dynamic>? data) =>
      ComfyUIWorkbenchPreferences(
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
          mode: data?['proxy_mode'] == 'manual'
              ? ProxyMode.manual
              : ProxyMode.auto,
          manualHost: data?['proxy_host'] is String
              ? data!['proxy_host'] as String
              : null,
          manualPort: switch (data?['proxy_port']) {
            final int port when port > 0 && port <= 65535 => port,
            _ => null,
          },
        ),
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
  };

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
