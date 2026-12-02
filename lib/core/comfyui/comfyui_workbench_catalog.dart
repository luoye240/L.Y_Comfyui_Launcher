import 'package:dio/dio.dart';

import 'comfyui_api_service.dart';
import 'comfyui_url_utils.dart';
import 'object_info_parser.dart';

class ComfyUIWorkbenchCatalog {
  ComfyUIWorkbenchCatalog._(this.url, this.version, this._definitions);

  final String url;
  final String? version;
  final Map<String, dynamic> _definitions;

  List<String> get checkpoints =>
      _choices('CheckpointLoaderSimple', 'ckpt_name');
  List<String> get diffusionModels => _choices('UNETLoader', 'unet_name');
  List<String> get textEncoders => _choices('CLIPLoader', 'clip_name');
  List<String> get vaes => _choices('VAELoader', 'vae_name');
  List<String> get loras => _choices('LoraLoader', 'lora_name');
  List<String> get samplers => _choices('KSampler', 'sampler_name');
  List<String> get schedulers => _choices('KSampler', 'scheduler');

  dynamic inputDefinition(String node, String field) =>
      _definitions[node]?['input']?['required']?[field] ??
      _definitions[node]?['input']?['optional']?[field];

  List<String> _choices(String node, String input) =>
      extractChoiceListFromObjectInfoField(
        _definitions[node]?['input']?['required']?[input],
      ) ??
      const [];

  Future<ComfyUIWorkbenchCatalog> refreshLoras() async {
    final api = ComfyUIApiService(
      baseUrl: url,
      receiveTimeout: const Duration(seconds: 8),
      followRedirects: false,
    );
    try {
      final node = await _readNode(api, 'LoraLoader');
      if (node.isEmpty) return this;
      return ComfyUIWorkbenchCatalog._(url, version, {
        ..._definitions,
        ...node,
      });
    } finally {
      api.dispose();
    }
  }

  static Future<ComfyUIWorkbenchCatalog> connect(String address) async {
    final url = normalizeComfyUIBaseUrl(address);
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException('Expected an HTTP(S) ComfyUI server URL.');
    }
    final api = ComfyUIApiService(
      baseUrl: url,
      receiveTimeout: const Duration(seconds: 8),
      followRedirects: false,
    );
    try {
      final stats = await api.getSystemStats();
      final nodes = await Future.wait([
        for (final name in [
          'CheckpointLoaderSimple',
          'UNETLoader',
          'CLIPLoader',
          'VAELoader',
          'LoraLoader',
          'KSampler',
          'EmptyLatentImage',
        ])
          _readNode(api, name),
      ]);
      return ComfyUIWorkbenchCatalog._(url, stats.version, {
        for (final node in nodes) ...node,
      });
    } finally {
      api.dispose();
    }
  }

  static Future<Map<String, dynamic>> _readNode(
    ComfyUIApiService api,
    String node,
  ) async {
    try {
      return await api.getObjectInfo(node);
    } on DioException catch (error) {
      if (error.response?.statusCode == 404) return {};
      rethrow;
    }
  }
}
