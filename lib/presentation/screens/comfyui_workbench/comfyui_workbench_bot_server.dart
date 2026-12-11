import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../../data/services/comfyui_lora_combo.dart';

/// Generated output entry returned to QQ Bot callers.
typedef BotJobImage = ({int pass, String filename, String path});

/// Completion result from the workbench queue for an isolated Bot job.
typedef BotJobResult = ({
  List<BotJobImage> images,
  int? durationMs,
  String? error,
});

/// Isolated Bot generation request parameters. Never mutates desktop UI state.
typedef BotGenerateRequest = ({
  String sessionId,
  String? positive,
  String? negative,
  int width,
  int height,
  ComfyUILoraCombo? combo,
  bool dualPass,
});

/// Audit entry shown in Settings so the user can inspect every Bot action.
class BotAuditEntry {
  const BotAuditEntry({
    required this.time,
    required this.method,
    required this.path,
    required this.sessionId,
    required this.status,
    required this.detail,
  });

  final DateTime time;
  final String method;
  final String path;
  final String sessionId;
  final int status;
  final String detail;
}

class _BotSessionState {
  String? positive;
  String? negative;
  int? width;
  int? height;
  String? comboId;
  String? comboName;
  bool dualPass = false;

  Map<String, Object?> toJson(String sessionId) => {
    'session_id': sessionId,
    'dual_pass': dualPass,
    if (width != null) 'width': width,
    if (height != null) 'height': height,
    'positive': positive ?? '',
    'negative': negative ?? '',
    'combo_id': comboId,
    'combo_name': comboName,
  };
}

class _BotJobRecord {
  _BotJobRecord({
    required this.jobId,
    required this.sessionId,
    required this.dualPass,
    required this.createdAt,
  });

  final String jobId;
  final String sessionId;
  final bool dualPass;
  final DateTime createdAt;
  String status = 'queued';
  int? durationMs;
  String? error;
  List<BotJobImage> images = const [];
}

/// Host callbacks connecting [WorkbenchBotServer] to `ComfyUIWorkbenchState` or a test stub.
class WorkbenchBotHost {
  const WorkbenchBotHost({
    required this.comfyConnected,
    required this.pass1WorkflowName,
    required this.pass2WorkflowName,
    required this.pass2Ready,
    required this.defaultWidth,
    required this.defaultHeight,
    required this.queuePending,
    required this.queueRunning,
    required this.sizePresets,
    required this.loadLoraCombos,
    required this.savePrompt,
    required this.reversePrompt,
    required this.submitGeneration,
  });

  final bool Function() comfyConnected;
  final String Function() pass1WorkflowName;
  final String? Function() pass2WorkflowName;
  final bool Function() pass2Ready;
  final int Function() defaultWidth;
  final int Function() defaultHeight;
  final int Function() queuePending;
  final bool Function() queueRunning;
  final List<({String label, int width, int height})> Function() sizePresets;
  final Future<List<ComfyUILoraCombo>> Function() loadLoraCombos;
  final String? Function({
    required String title,
    required String text,
    String category,
  })
  savePrompt;
  final Future<({String? text, String? model, String? error})> Function({
    required String mode,
    required List<int> bytes,
    required String filename,
    String? model,
  })?
  reversePrompt;
  final ({
    String? jobId,
    Future<BotJobResult>? done,
    String? error,
    int statusCode,
  })
  Function(BotGenerateRequest request)
  submitGeneration;
}

/// Restricted loopback HTTP API gateway for SnowLuma / QQ Bot frameworks.
class WorkbenchBotServer extends ChangeNotifier {
  WorkbenchBotServer(this.host);

  static const int maxAuditEntries = 50;
  static const int minSide = 256;

  final WorkbenchBotHost host;

  HttpServer? _server;
  bool _starting = false;
  String? _lastError;
  int? _boundPort;
  String _token = '';
  int _maxWidth = 2048;
  int _maxHeight = 2048;
  int _maxQueue = 5;
  bool _allowReverse = true;
  bool _allowSavePrompt = true;
  bool _disposed = false;
  final Map<String, _BotSessionState> _sessions = {};
  final Map<String, _BotJobRecord> _jobs = {};
  final List<BotAuditEntry> _audit = [];

  bool get running => _server != null;
  bool get starting => _starting;
  int? get boundPort => _boundPort;
  String? get lastError => _lastError;
  List<BotAuditEntry> get auditEntries => List.unmodifiable(_audit);

  static String generateToken() {
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final rng = Random.secure();
    return List.generate(32, (_) => chars[rng.nextInt(chars.length)]).join();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }

  /// Syncs runtime policy from preferences, starting or stopping the loopback listener.
  Future<void> applyPolicy({
    required bool enabled,
    required int port,
    required String token,
    required int maxWidth,
    required int maxHeight,
    required int maxQueue,
    required bool allowReverse,
    required bool allowSavePrompt,
  }) async {
    if (_disposed) return;
    _token = token.trim();
    _maxWidth = maxWidth.clamp(minSide, 4096);
    _maxHeight = maxHeight.clamp(minSide, 4096);
    _maxQueue = maxQueue.clamp(1, 20);
    _allowReverse = allowReverse;
    _allowSavePrompt = allowSavePrompt;

    if (!enabled) {
      await stop();
      return;
    }
    if (_server != null && _boundPort == port) {
      _notify();
      return;
    }
    await stop();
    await _start(port);
  }

  Future<void> _start(int port) async {
    if (_starting || _disposed) return;
    if (_token.isEmpty) {
      _lastError = 'Token 不能为空';
      _notify();
      return;
    }
    _starting = true;
    _lastError = null;
    _notify();
    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      if (_disposed) {
        await server.close(force: true);
        return;
      }
      _server = server;
      _boundPort = server.port;
      unawaited(
        server.forEach(_handleRequest).catchError((Object _) {
          // Listener closed during shutdown.
        }),
      );
    } catch (error) {
      _lastError = '端口 $port 启动失败：$error';
      _server = null;
      _boundPort = null;
    } finally {
      _starting = false;
      _notify();
    }
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    _boundPort = null;
    if (s != null) {
      try {
        await s.close(force: true);
      } catch (_) {}
      _notify();
    }
  }

  _BotSessionState _sessionOf(String rawId) {
    final key = rawId.trim().isEmpty ? 'default' : rawId.trim();
    return _sessions.putIfAbsent(key, _BotSessionState.new);
  }

  void _recordAudit(
    String method,
    String path,
    String sessionId,
    int status,
    String detail,
  ) {
    _audit.insert(
      0,
      BotAuditEntry(
        time: DateTime.now(),
        method: method,
        path: path,
        sessionId: sessionId,
        status: status,
        detail: detail,
      ),
    );
    if (_audit.length > maxAuditEntries) {
      _audit.removeRange(maxAuditEntries, _audit.length);
    }
    _notify();
  }

  bool _isAuthorized(HttpRequest req) {
    if (_token.isEmpty) return false;
    final header = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
    return header == 'Bearer $_token';
  }

  Future<void> _sendJson(
    HttpRequest req,
    int statusCode,
    Map<String, Object?> payload, {
    String? auditSession,
    String? auditDetail,
  }) async {
    req.response.statusCode = statusCode;
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(payload));
    await req.response.close();
    if (auditDetail != null) {
      _recordAudit(
        req.method,
        req.uri.path,
        auditSession ?? '-',
        statusCode,
        auditDetail,
      );
    }
  }

  Future<void> _sendError(
    HttpRequest req,
    int statusCode,
    String code,
    String message, {
    String? auditSession,
  }) => _sendJson(
    req,
    statusCode,
    {'ok': false, 'code': code, 'error': message},
    auditSession: auditSession,
    auditDetail: '$code: $message',
  );

  Future<Map<String, dynamic>?> _readJsonBody(HttpRequest req) async {
    try {
      final raw = await utf8.decoder.bind(req).join();
      if (raw.trim().isEmpty) return <String, dynamic>{};
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final path = req.uri.path;
    final method = req.method.toUpperCase();
    try {
      if (method == 'GET' && path == '/api/v1/health') {
        await _sendJson(req, HttpStatus.ok, {
          'ok': true,
          'data': {
            'service': 'L.Y_Comfyui_Launcher',
            'version': '1.0.0',
            'comfy_connected': host.comfyConnected(),
          },
        });
        return;
      }

      if (!_isAuthorized(req)) {
        await _sendError(
          req,
          HttpStatus.unauthorized,
          'UNAUTHORIZED',
          'Missing or invalid Bearer token',
        );
        return;
      }

      if (method == 'GET' && path == '/api/v1/state') {
        final sid = (req.uri.queryParameters['session_id'] ?? 'default').trim();
        final session = _sessionOf(sid);
        await _sendJson(req, HttpStatus.ok, {
          'ok': true,
          'data': {
            'comfy_connected': host.comfyConnected(),
            'pass1_workflow': host.pass1WorkflowName(),
            'pass2_workflow': host.pass2WorkflowName(),
            'pass2_ready': host.pass2Ready(),
            'limits': {
              'min_side': minSide,
              'max_width': _maxWidth,
              'max_height': _maxHeight,
              'max_queue': _maxQueue,
              'allow_reverse': _allowReverse,
              'allow_save_prompt': _allowSavePrompt,
            },
            'bot_session': {
              ...session.toJson(sid.isEmpty ? 'default' : sid),
              'effective_width': session.width ?? host.defaultWidth(),
              'effective_height': session.height ?? host.defaultHeight(),
            },
            'size_presets': [
              for (final p in host.sizePresets())
                {'label': p.label, 'width': p.width, 'height': p.height},
            ],
            'queue_pending': host.queuePending(),
            'queue_running': host.queueRunning(),
          },
        });
        return;
      }

      if (method == 'GET' && path == '/api/v1/lora-combos') {
        final combos = await host.loadLoraCombos();
        await _sendJson(
          req,
          HttpStatus.ok,
          {
            'ok': true,
            'data': {
              'combos': [
                for (final c in combos)
                  {
                    'id': c.id,
                    'name': c.name,
                    if (c.folder != null) 'folder': c.folder,
                    'favorite': c.favorite,
                    'loras': [
                      for (final l in c.loras)
                        {
                          'name': l.name,
                          'model_strength': l.modelStrength,
                          'clip_strength': l.clipStrength,
                          'active': l.active,
                        },
                    ],
                  },
              ],
            },
          },
          auditDetail: '列出 ${combos.length} 个 LoRA 组合',
        );
        return;
      }

      if (method == 'GET' && path.startsWith('/api/v1/jobs/')) {
        final jobId = path.substring('/api/v1/jobs/'.length).trim();
        final job = _jobs[jobId];
        if (job == null) {
          await _sendError(
            req,
            HttpStatus.notFound,
            'JOB_NOT_FOUND',
            '未找到任务 $jobId',
          );
          return;
        }
        final includeBase64 = req.uri.queryParameters['include_base64'] == '1';
        await _sendJson(req, HttpStatus.ok, {
          'ok': true,
          'data': await _jobPayload(job, includeBase64: includeBase64),
        });
        return;
      }

      if (method != 'POST') {
        await _sendError(
          req,
          HttpStatus.notFound,
          'NOT_FOUND',
          'Unsupported route $method $path',
        );
        return;
      }

      final body = await _readJsonBody(req);
      if (body == null) {
        await _sendError(
          req,
          HttpStatus.badRequest,
          'INVALID_JSON',
          '请求体必须是合法 JSON 对象',
        );
        return;
      }

      final sid = (body['session_id'] as String? ?? 'default').trim();
      final sessionKey = sid.isEmpty ? 'default' : sid;

      switch (path) {
        case '/api/v1/session/reset':
          _sessions.remove(sessionKey);
          await _sendJson(
            req,
            HttpStatus.ok,
            {'ok': true, 'data': _sessionOf(sessionKey).toJson(sessionKey)},
            auditSession: sessionKey,
            auditDetail: '重置隔离会话',
          );
          return;

        case '/api/v1/settings':
          await _handleSettings(req, body, sessionKey);
          return;

        case '/api/v1/lora-combos/select':
          await _handleSelectCombo(req, body, sessionKey);
          return;

        case '/api/v1/prompts/save':
          await _handleSavePrompt(req, body, sessionKey);
          return;

        case '/api/v1/reverse-prompt':
          await _handleReversePrompt(req, body, sessionKey);
          return;

        case '/api/v1/generate':
          await _handleGenerate(req, body, sessionKey);
          return;

        default:
          await _sendError(
            req,
            HttpStatus.notFound,
            'NOT_FOUND',
            'Unsupported route $method $path',
            auditSession: sessionKey,
          );
          return;
      }
    } catch (error) {
      try {
        await _sendError(
          req,
          HttpStatus.internalServerError,
          'INTERNAL_ERROR',
          error.toString(),
        );
      } catch (_) {
        // Response headers may have already been sent before the failure.
      }
    }
  }

  int? _snapSide(Object? raw, int maxLimit) {
    final n = switch (raw) {
      final int v => v,
      final num v => v.round(),
      _ => null,
    };
    if (n == null || n < minSide || n > maxLimit) return null;
    return (n ~/ 8) * 8;
  }

  Future<ComfyUILoraCombo?> _resolveCombo(
    Object? rawId,
    Object? rawName,
  ) async {
    final id = rawId is String ? rawId.trim() : '';
    final name = rawName is String ? rawName.trim() : '';
    if (id.isEmpty && name.isEmpty) return null;
    final combos = await host.loadLoraCombos();
    if (id.isNotEmpty) {
      return combos.where((c) => c.id == id).firstOrNull;
    }
    final exact = combos
        .where((c) => c.name.toLowerCase() == name.toLowerCase())
        .firstOrNull;
    return exact;
  }

  Future<void> _handleSettings(
    HttpRequest req,
    Map<String, dynamic> body,
    String sid,
  ) async {
    final session = _sessionOf(sid);
    int? nextW;
    int? nextH;
    if (body.containsKey('width')) {
      nextW = _snapSide(body['width'], _maxWidth);
      if (nextW == null) {
        await _sendError(
          req,
          HttpStatus.badRequest,
          'INVALID_SIZE',
          'width 必须在 $minSide..$_maxWidth 之间',
          auditSession: sid,
        );
        return;
      }
    }
    if (body.containsKey('height')) {
      nextH = _snapSide(body['height'], _maxHeight);
      if (nextH == null) {
        await _sendError(
          req,
          HttpStatus.badRequest,
          'INVALID_SIZE',
          'height 必须在 $minSide..$_maxHeight 之间',
          auditSession: sid,
        );
        return;
      }
    }
    if (body.containsKey('dual_pass')) {
      final dp = body['dual_pass'];
      if (dp is! bool) {
        await _sendError(
          req,
          HttpStatus.badRequest,
          'INVALID_DUAL_PASS',
          'dual_pass 必须为布尔值',
          auditSession: sid,
        );
        return;
      }
      if (dp && !host.pass2Ready()) {
        await _sendError(
          req,
          HttpStatus.badRequest,
          'PASS2_NOT_CONFIGURED',
          '工作台尚未配置二采工作流快照',
          auditSession: sid,
        );
        return;
      }
      session.dualPass = dp;
    }

    if (body.containsKey('combo_id') || body.containsKey('combo_name')) {
      final clear =
          (body['combo_id'] == null || body['combo_id'] == '') &&
          (body['combo_name'] == null || body['combo_name'] == '');
      if (clear) {
        session.comboId = null;
        session.comboName = null;
      } else {
        final found = await _resolveCombo(body['combo_id'], body['combo_name']);
        if (found == null) {
          await _sendError(
            req,
            HttpStatus.notFound,
            'COMBO_NOT_FOUND',
            '未找到指定的已保存 LoRA 组合',
            auditSession: sid,
          );
          return;
        }
        session.comboId = found.id;
        session.comboName = found.name;
      }
    }

    if (nextW != null) session.width = nextW;
    if (nextH != null) session.height = nextH;
    if (body.containsKey('positive') && body['positive'] is String) {
      session.positive = body['positive'] as String;
    }
    if (body.containsKey('negative') && body['negative'] is String) {
      session.negative = body['negative'] as String;
    }

    await _sendJson(
      req,
      HttpStatus.ok,
      {'ok': true, 'data': session.toJson(sid)},
      auditSession: sid,
      auditDetail:
          '更新隔离会话参数 (${session.width ?? host.defaultWidth()}x${session.height ?? host.defaultHeight()}, dual=${session.dualPass})',
    );
  }

  Future<void> _handleSelectCombo(
    HttpRequest req,
    Map<String, dynamic> body,
    String sid,
  ) async {
    final session = _sessionOf(sid);
    final rawId = body['combo_id'];
    final rawName = body['combo_name'];
    if ((rawId == null || '$rawId'.trim().isEmpty) &&
        (rawName == null || '$rawName'.trim().isEmpty)) {
      session.comboId = null;
      session.comboName = null;
      await _sendJson(
        req,
        HttpStatus.ok,
        {'ok': true, 'data': session.toJson(sid)},
        auditSession: sid,
        auditDetail: '清空 Bot 会话 LoRA 组合选择',
      );
      return;
    }
    final found = await _resolveCombo(rawId, rawName);
    if (found == null) {
      await _sendError(
        req,
        HttpStatus.notFound,
        'COMBO_NOT_FOUND',
        '仅允许选用已有 LoRA 组合；未找到指定组合',
        auditSession: sid,
      );
      return;
    }
    session.comboId = found.id;
    session.comboName = found.name;
    await _sendJson(
      req,
      HttpStatus.ok,
      {'ok': true, 'data': session.toJson(sid)},
      auditSession: sid,
      auditDetail: '选用 LoRA 组合「${found.name}」',
    );
  }

  Future<void> _handleSavePrompt(
    HttpRequest req,
    Map<String, dynamic> body,
    String sid,
  ) async {
    if (!_allowSavePrompt) {
      await _sendError(
        req,
        HttpStatus.forbidden,
        'PERMISSION_DENIED',
        '设置中未开启 Bot 保存提示词权限',
        auditSession: sid,
      );
      return;
    }
    final session = _sessionOf(sid);
    final rawText = (body['positive'] as String?) ?? session.positive ?? '';
    final text = rawText.trim();
    if (text.isEmpty) {
      await _sendError(
        req,
        HttpStatus.badRequest,
        'EMPTY_PROMPT',
        '提示词内容不能为空',
        auditSession: sid,
      );
      return;
    }
    final title = (body['title'] as String? ?? '').trim();
    final category = (body['category'] as String? ?? 'QQBot').trim();
    final id = host.savePrompt(
      title: title.isEmpty ? 'QQBot 提示词' : title,
      text: text,
      category: category.isEmpty ? 'QQBot' : category,
    );
    await _sendJson(
      req,
      HttpStatus.ok,
      {
        'ok': true,
        'data': {
          'id': id,
          'title': title.isEmpty ? 'QQBot 提示词' : title,
          'category': category.isEmpty ? 'QQBot' : category,
        },
      },
      auditSession: sid,
      auditDetail: '追加保存提示词「${title.isEmpty ? 'QQBot 提示词' : title}」',
    );
  }

  Future<void> _handleReversePrompt(
    HttpRequest req,
    Map<String, dynamic> body,
    String sid,
  ) async {
    if (!_allowReverse) {
      await _sendError(
        req,
        HttpStatus.forbidden,
        'PERMISSION_DENIED',
        '设置中未开启 Bot 本地反推权限',
        auditSession: sid,
      );
      return;
    }
    final rev = host.reversePrompt;
    if (rev == null) {
      await _sendError(
        req,
        HttpStatus.serviceUnavailable,
        'REVERSE_UNAVAILABLE',
        '工作台本地反推模块尚未就绪',
        auditSession: sid,
      );
      return;
    }
    final mode = (body['mode'] as String? ?? 'tag').trim().toLowerCase();
    if (mode != 'tag' && mode != 'nl') {
      await _sendError(
        req,
        HttpStatus.badRequest,
        'INVALID_MODE',
        'mode 仅支持 tag 或 nl',
        auditSession: sid,
      );
      return;
    }

    List<int>? bytes;
    var filename = 'qq_image.png';
    final b64 = body['image_base64'] as String?;
    final path = body['image_path'] as String?;
    if (b64 != null && b64.trim().isNotEmpty) {
      try {
        final cleaned = b64.contains(',') ? b64.split(',').last : b64.trim();
        bytes = base64Decode(cleaned);
      } catch (_) {
        await _sendError(
          req,
          HttpStatus.badRequest,
          'INVALID_IMAGE',
          'image_base64 解码失败',
          auditSession: sid,
        );
        return;
      }
    } else if (path != null && path.trim().isNotEmpty) {
      final f = File(path.trim());
      if (!f.existsSync()) {
        await _sendError(
          req,
          HttpStatus.badRequest,
          'IMAGE_NOT_FOUND',
          '未找到指定图片文件',
          auditSession: sid,
        );
        return;
      }
      bytes = await f.readAsBytes();
      filename = f.uri.pathSegments.last;
    }
    if (bytes == null || bytes.isEmpty) {
      await _sendError(
        req,
        HttpStatus.badRequest,
        'MISSING_IMAGE',
        '请提供 image_base64 或 image_path',
        auditSession: sid,
      );
      return;
    }

    final sw = Stopwatch()..start();
    final res = await rev(
      mode: mode,
      bytes: bytes,
      filename: filename,
      model: body['model'] as String?,
    );
    sw.stop();
    if (res.error != null || res.text == null) {
      await _sendError(
        req,
        HttpStatus.badRequest,
        'REVERSE_FAILED',
        res.error ?? '本地反推失败',
        auditSession: sid,
      );
      return;
    }
    await _sendJson(
      req,
      HttpStatus.ok,
      {
        'ok': true,
        'data': {
          'mode': mode,
          'model': res.model,
          'text': res.text,
          'duration_ms': sw.elapsedMilliseconds,
        },
      },
      auditSession: sid,
      auditDetail: '本地反推($mode) -> ${res.model ?? ''}',
    );
  }

  Future<void> _handleGenerate(
    HttpRequest req,
    Map<String, dynamic> body,
    String sid,
  ) async {
    if (!host.comfyConnected()) {
      await _sendError(
        req,
        HttpStatus.serviceUnavailable,
        'COMFY_DISCONNECTED',
        'ComfyUI 尚未连接',
        auditSession: sid,
      );
      return;
    }
    if (host.queuePending() >= _maxQueue) {
      await _sendError(
        req,
        HttpStatus.tooManyRequests,
        'QUEUE_FULL',
        '生图排队已满（上限 $_maxQueue）',
        auditSession: sid,
      );
      return;
    }

    final session = _sessionOf(sid);
    final width = body.containsKey('width')
        ? _snapSide(body['width'], _maxWidth)
        : (session.width ?? host.defaultWidth());
    final height = body.containsKey('height')
        ? _snapSide(body['height'], _maxHeight)
        : (session.height ?? host.defaultHeight());
    if (width == null || height == null) {
      await _sendError(
        req,
        HttpStatus.badRequest,
        'INVALID_SIZE',
        'width/height 必须在 $minSide..$_maxWidth/$_maxHeight 之间',
        auditSession: sid,
      );
      return;
    }

    final dualPass = body.containsKey('dual_pass')
        ? body['dual_pass'] == true
        : session.dualPass;
    if (dualPass && !host.pass2Ready()) {
      await _sendError(
        req,
        HttpStatus.badRequest,
        'PASS2_NOT_CONFIGURED',
        '请求使用双采，但工作台尚未配置二采工作流快照',
        auditSession: sid,
      );
      return;
    }

    ComfyUILoraCombo? combo;
    if (body.containsKey('combo_id') || body.containsKey('combo_name')) {
      final hasRef =
          (body['combo_id'] != null && '${body['combo_id']}'.trim().isNotEmpty) ||
          (body['combo_name'] != null &&
              '${body['combo_name']}'.trim().isNotEmpty);
      if (hasRef) {
        combo = await _resolveCombo(body['combo_id'], body['combo_name']);
        if (combo == null) {
          await _sendError(
            req,
            HttpStatus.notFound,
            'COMBO_NOT_FOUND',
            '未找到指定的已有 LoRA 组合',
            auditSession: sid,
          );
          return;
        }
      }
    } else if (session.comboId != null) {
      combo = await _resolveCombo(session.comboId, null);
    }

    final positive = body.containsKey('positive')
        ? body['positive'] as String?
        : session.positive;
    final negative = body.containsKey('negative')
        ? body['negative'] as String?
        : session.negative;

    final submission = host.submitGeneration((
      sessionId: sid,
      positive: positive,
      negative: negative,
      width: width,
      height: height,
      combo: combo,
      dualPass: dualPass,
    ));

    if (submission.error != null || submission.jobId == null) {
      await _sendError(
        req,
        submission.statusCode,
        'GENERATE_REJECTED',
        submission.error ?? '提交出图失败',
        auditSession: sid,
      );
      return;
    }

    final record = _BotJobRecord(
      jobId: submission.jobId!,
      sessionId: sid,
      dualPass: dualPass,
      createdAt: DateTime.now(),
    );
    _jobs[record.jobId] = record;

    final doneFuture = submission.done;
    if (doneFuture != null) {
      record.status = 'running';
      unawaited(
        doneFuture.then((res) {
          record.durationMs = res.durationMs;
          if (res.error != null) {
            record.status = 'failed';
            record.error = res.error;
          } else {
            record.status = 'completed';
            record.images = res.images;
          }
        }),
      );
    }

    final waitSeconds = switch (body['wait_seconds']) {
      final int v => v.clamp(0, 300),
      final num v => v.round().clamp(0, 300),
      _ => 0,
    };
    if (waitSeconds > 0 && doneFuture != null) {
      try {
        await doneFuture.timeout(Duration(seconds: waitSeconds));
      } on TimeoutException {
        // Still running; return queued/running job payload so Bot can poll.
      }
    }

    final includeBase64 = body['include_base64'] == true;
    await _sendJson(
      req,
      HttpStatus.ok,
      {
        'ok': true,
        'data': await _jobPayload(record, includeBase64: includeBase64),
      },
      auditSession: sid,
      auditDetail:
          '出图 ${width}x$height · ${dualPass ? '双采' : '单采'}${combo != null ? ' · 组合:${combo.name}' : ''} -> ${record.jobId}',
    );
  }

  Future<Map<String, Object?>> _jobPayload(
    _BotJobRecord job, {
    required bool includeBase64,
  }) async => {
    'job_id': job.jobId,
    'session_id': job.sessionId,
    'status': job.status,
    'dual_pass': job.dualPass,
    if (job.durationMs != null) 'duration_ms': job.durationMs,
    if (job.error != null) 'error': job.error,
    'images': [
      for (final img in job.images)
        {
          'pass': img.pass,
          'filename': img.filename,
          'path': img.path,
          if (includeBase64) 'base64': await _encodeFileBase64(img.path),
        },
    ],
  };

  Future<String?> _encodeFileBase64(String path) async {
    try {
      final f = File(path);
      if (!f.existsSync()) return null;
      return base64Encode(await f.readAsBytes());
    } catch (_) {
      return null;
    }
  }
}
