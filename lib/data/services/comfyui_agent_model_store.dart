import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../core/comfyui/comfyui_files.dart';
import '../../core/storage/secure_storage_service.dart';

class ComfyUIAgentModelSettings {
  const ComfyUIAgentModelSettings({
    this.baseUrl = 'https://api.siliconflow.cn/v1',
    this.model = 'deepseek-ai/DeepSeek-V4-Flash',
    this.supportsVision = false,
  });

  final String baseUrl;
  final String model;
  final bool supportsVision;

  factory ComfyUIAgentModelSettings.validated(
    String address,
    String model, {
    bool supportsVision = false,
  }) {
    final uri = Uri.tryParse(address.trim());
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'https' &&
            !(uri.scheme == 'http' &&
                const {'localhost', '127.0.0.1', '::1'}.contains(uri.host))) ||
        model.trim().isEmpty) {
      throw const FormatException('Invalid model configuration');
    }
    return ComfyUIAgentModelSettings(
      baseUrl: uri.toString().replaceFirst(RegExp(r'/+$'), ''),
      model: model.trim(),
      supportsVision: supportsVision,
    );
  }
}

class ComfyUIAgentModelStore {
  ComfyUIAgentModelStore(this.directory, {SecureStorageService? secureStorage})
    : _secure = secureStorage ?? SecureStorageService();

  final Directory directory;
  final SecureStorageService _secure;
  File get _file => File(p.join(directory.path, 'agent-model.json'));

  String _credential(ComfyUIAgentModelSettings settings) {
    final storage = p.normalize(directory.absolute.path);
    final scope = Platform.isWindows ? storage.toLowerCase() : storage;
    final id = sha256.convert(utf8.encode('$scope\n${settings.baseUrl}'));
    return 'comfyui_workbench_$id';
  }

  Future<ComfyUIAgentModelSettings> load() async {
    if (!await _file.exists()) return const ComfyUIAgentModelSettings();
    final data = jsonDecode(await _file.readAsString()) as Map;
    return ComfyUIAgentModelSettings.validated(
      data['base_url'] as String,
      data['model'] as String,
      supportsVision: data['supports_vision'] == true,
    );
  }

  Future<String?> readKey(ComfyUIAgentModelSettings settings) =>
      _secure.getPromptAssistantApiKey(_credential(settings));

  Future<void> save(ComfyUIAgentModelSettings settings, String apiKey) async {
    if (apiKey.trim().isNotEmpty) {
      await _secure.savePromptAssistantApiKey(_credential(settings), apiKey);
    }
    await writeComfyUIFile(
      _file,
      utf8.encode(
        jsonEncode({
          'base_url': settings.baseUrl,
          'model': settings.model,
          'supports_vision': settings.supportsVision,
        }),
      ),
    );
  }
}
