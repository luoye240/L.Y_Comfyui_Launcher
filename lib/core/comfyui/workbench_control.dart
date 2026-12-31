import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

part 'workbench_style.dart';

typedef ControlMap = Map<String, dynamic>;

/// Owner-approved scalar generation defaults, not a path or an imported draft.
class ControlWorkflowSnapshot {
  ControlWorkflowSnapshot({
    required this.graphDigest,
    required Set<String> fields,
    Map<String, Object?> slots = const {},
    Map<String, Map<String, Object?>> nodes = const {},
    List<Map<String, Object?>> loras = const [],
    List<Map<String, Object?>> loraEdits = const [],
  }) : fields = Set.unmodifiable(fields),
       slots = Map.unmodifiable(slots),
       nodes = Map.unmodifiable({
         for (final e in nodes.entries)
           e.key: Map<String, Object?>.unmodifiable(e.value),
       }),
       loras = List.unmodifiable(
         loras.map((x) => Map<String, Object?>.unmodifiable(x)),
       ),
       loraEdits = List.unmodifiable(
         loraEdits.map((x) => Map<String, Object?>.unmodifiable(x)),
       );
  final String graphDigest;
  final Set<String> fields;
  final Map<String, Object?> slots;
  final Map<String, Map<String, Object?>> nodes;
  final List<Map<String, Object?>> loras, loraEdits;
  late final String revision = WorkbenchControl.fingerprintJson([
    graphDigest,
    fields.toList()..sort(),
    slots,
    nodes,
    loras,
    loraEdits,
  ]);
}

// JSON object key order may change when retrying via another client.
Object? _canonical(Object? value) {
  if (value is ControlMap) {
    return {
      for (final k in value.keys.toList()..sort()) k: _canonical(value[k]),
    };
  }
  if (value is List) return value.map(_canonical).toList();
  return value;
}

typedef ControlRun = ({
  Future<int?> done,
  void Function() cancel,
  String? Function() preview,
});
typedef ControlPlan = ({ControlMap settings, ControlRun Function() start});

/// Internal indication from the native queue that no generation was accepted.
class ControlPreflightFailure implements Exception {
  const ControlPreflightFailure({this.cancelled = false});
  final bool cancelled;
}

class ControlError implements Exception {
  const ControlError(this.code, {this.node, this.index});
  final String code;
  final String? node;
  final int? index;
}

void requireControl(bool valid, String code) {
  if (!valid) throw ControlError(code);
}

class _ControlJob {
  _ControlJob(this.settings);
  final ControlMap settings;
  String state = 'running';
  String? error;
  int? duration;
  String? thumbnail;
  bool viewed = false, revoked = false;
  void Function()? cancel;
  ControlMap describe(String id) => {
    'job': id,
    'status': state,
    if (error != null) 'error': error,
    if (duration != null) 'duration_ms': duration,
  };
}

/// One capability per running workbench. No disk-backed sessions or job imports.
class WorkbenchControl {
  WorkbenchControl({
    required this.digest,
    required this.query,
    required this.prepare,
    required int budget,
    this.port = 18746,
    Set<String>? permissions,
    Set<String> denied = const {},
    Map<String, ControlWorkflowSnapshot> snapshots = const {},
    this.onActivity,
  }) : permissions = permissions == null ? null : Set.unmodifiable(permissions),
       denied = Set.unmodifiable(denied),
       _snapshots = Map.unmodifiable(snapshots),
       _budget = budget,
       remaining = budget {
    requireControl(
      RegExp(r'^[a-f0-9]{64}$').hasMatch(digest),
      'invalid_digest',
    );
    requireControl(
      budget >= 0 && budget <= 100 && port >= 0 && port <= 65535,
      'invalid_limits',
    );
  }
  static String tokenDigest(String token) =>
      sha256.convert(utf8.encode(token)).toString();
  Set<String>? permissions;
  Set<String> denied;
  Map<String, ControlWorkflowSnapshot> _snapshots;
  ControlWorkflowSnapshot? snapshot(Object? id) => _snapshots[id];
  int scopeRevision = 1, _spent = 0;
  int _budget;
  final _pinned = <String, String>{};
  bool matchesWorkflow(String id, String signature) =>
      !_pinned.containsKey(id) || _pinned[id] == signature;
  bool pinWorkflow(String id, String signature) =>
      _pinned.putIfAbsent(id, () => signature) == signature;
  bool allowed(String key) => !denied.contains(key);
  int get budget => _budget;

  // Desktop-only. Never commit other pending edits as a side effect.
  static bool workflowGrantKey(String id, String key) =>
      key == 'flow:$id:generate' ||
      key == 'flow:$id:style' ||
      key == 'mode:$id:text' ||
      key == 'mode:$id:image' ||
      key.startsWith('field:$id:');
  void grantWorkflow(String id, String digest, {required bool enable}) {
    requireControl(!_closed && permissions != null, 'immutable_scope');
    final next = denied.where((k) => !workflowGrantKey(id, k)).toSet();
    if (!enable) next.addAll({'flow:$id:generate', 'flow:$id:style'});
    if (enable) _pinned[id] = digest;
    final retained = Map.of(_snapshots);
    if (retained[id]?.graphDigest != digest) retained.remove(id);
    updateScope(
      permissions: permissions!,
      denied: next,
      budget: _budget,
      snapshots: retained,
    );
  }

  bool _jobAllowed(_ControlJob job) {
    if (permissions == null) return true;
    final flow = job.settings['workflow'];
    final style = job.settings['_style'] == true;
    final loras = job.settings['loras'];
    final approvedSnapshot = job.settings['_snapshot'];
    return permissions!.contains('generate') &&
        approvedSnapshot == snapshot(flow)?.revision &&
        (job.settings['_uses_loras'] != true ||
            permissions!.contains('loras')) &&
        (!style || permissions!.contains('style')) &&
        (!(loras is List && loras.isNotEmpty) ||
            permissions!.contains('loras')) &&
        allowed('flow:$flow:${style ? "style" : "generate"}') &&
        ((job.settings['_required_keys'] as List?) ?? const []).every(
          (k) => k is String && allowed(k),
        );
  }

  /// Only the trusted desktop calls this. Never expose permission writes over MCP.
  void updateScope({
    required Set<String> permissions,
    required Set<String> denied,
    required int budget,
    Map<String, ControlWorkflowSnapshot>? snapshots,
  }) {
    requireControl(!_closed && this.permissions != null, 'immutable_scope');
    requireControl(budget >= 0 && budget <= 100, 'invalid_limits');
    this.permissions = Set.unmodifiable(permissions);
    this.denied = Set.unmodifiable(denied);
    if (snapshots != null) _snapshots = Map.unmodifiable(snapshots);
    _budget = budget;
    remaining = max(0, _budget - _spent);
    scopeRevision++;
    for (final job in _jobs.values) {
      if (!_jobAllowed(job)) {
        job.revoked = true;
        job.thumbnail = null;
        if (job.settings['_style'] == true) _loop.reason ??= 'scope_changed';
        if (job.state == 'running') {
          try {
            job.cancel?.call();
          } on Object {
            /* already submitted */
          }
          job.state = 'cancelling';
        }
      }
    }
  }

  bool canResearch(String action) =>
      permissions?.contains('loras') == true &&
      permissions?.contains('knowledge') == true &&
      permissions?.contains(action) == true;
  static String fingerprintJson(Object? value) =>
      sha256.convert(utf8.encode(jsonEncode(_canonical(value)))).toString();
  final void Function(String client, String action, String outcome)? onActivity;
  final String digest;
  final int port;
  final Future<ControlMap> Function(String, ControlMap) query;
  final FutureOr<ControlPlan> Function(ControlMap) prepare;
  bool _preparing = false;
  final _jobs = <String, _ControlJob>{};
  final _requests = <String, ({String fingerprint, String id})>{};
  int remaining;
  final _loop = _StyleLoop();
  ControlMap get styleStatus => _loop.status();
  String? desktopThumbnail(String job) =>
      _closed ? null : _jobs[job]?.thumbnail;
  void pauseStyle(bool pause) {
    _loop.desktopPause = pause;
    if (!pause) _loop.agentPause = false;
  }

  HttpServer? _server;
  bool _closed = false;

  Future<int> listen() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    if (_closed) {
      await server.close(force: true);
      return 0;
    }
    _server = server;
    server.listen(_handle, onError: (Object _) {});
    return server.port;
  }

  Future<void> close({bool cancelJobs = false}) async {
    if (_closed) return;
    _closed = true;
    for (final j in _jobs.values) {
      j.thumbnail = null;
    }
    if (cancelJobs) {
      for (final job in _jobs.values) {
        if (job.state == 'running') {
          try {
            job.cancel?.call();
          } on Object {
            /* still revoke access */
          }
        }
      }
    }
    await _server?.close(force: true);
  }

  bool _authorized(HttpRequest req) {
    final headers = req.headers['authorization'];
    if (headers == null ||
        headers.length != 1 ||
        !headers.single.startsWith('Bearer ')) {
      return false;
    }
    final token = headers.single.substring(7);
    if (token.length < 32 || token.length > 256) return false;
    final actual = sha256.convert(utf8.encode(token)).toString();
    var delta = 0;
    for (var i = 0; i < 64; i++) {
      delta |= actual.codeUnitAt(i) ^ digest.codeUnitAt(i);
    }
    return delta == 0;
  }

  Future<void> _handle(HttpRequest req) async {
    final resp = req.response;
    String? client;
    var action = 'invalid';
    var outcome = 'invalid_request';
    resp.headers.contentType = ContentType.json;
    resp.headers.set('Cache-Control', 'no-store');
    try {
      if (req.method != 'POST' ||
          req.uri.path != '/v1/control' ||
          req.headers['origin'] != null ||
          !_authorized(req)) {
        resp.statusCode = 403;
        throw const ControlError('forbidden');
      }
      requireControl(
        req.headers.contentType?.mimeType == 'application/json',
        'json_required',
      );
      final label = req.headers['x-ly-client']?.firstOrNull;
      client = const {'CLI', 'MCP', 'Codex', 'DeepSeek Harness'}.contains(label)
          ? label!
          : 'HTTP';
      final raw = <int>[];
      await for (final chunk in req.timeout(const Duration(seconds: 5))) {
        requireControl(raw.length + chunk.length <= 65536, 'too_large');
        raw.addAll(chunk);
      }
      final data = jsonDecode(utf8.decode(raw));
      requireControl(
        data is ControlMap &&
            data.length == 2 &&
            data['action'] is String &&
            data['args'] is ControlMap,
        'invalid_envelope',
      );
      if (const {
        'status',
        'models',
        'workflows',
        'loras',
        'combinations',
        'generate',
        'knowledge',
        'research',
        'annotate',
        'jobs_result',
        'jobs_status',
        'jobs_cancel',
        'compare',
        'style_start',
        'style_step',
        'style_preview',
        'style_review',
        'style_status',
        'style_pause',
        'style_resume',
        'style_finish',
      }.contains(data['action'])) {
        action = data['action'] as String;
      }
      final result = await execute(
        data['action'] as String,
        data['args'] as ControlMap,
      );
      requireControl(!_closed, 'closed');
      outcome = 'ok';
      resp.write(jsonEncode({'ok': true, 'data': result}));
    } catch (e) {
      outcome = e is ControlError ? e.code : 'invalid_request';
      if (resp.statusCode == 200) resp.statusCode = 400;
      resp.write(
        jsonEncode({
          'ok': false,
          'error': e is ControlError ? e.code : 'invalid_request',
          if (e is ControlError && (e.node != null || e.index != null))
            'detail': {
              if (e.node case final n?) 'node': n,
              if (e.index case final i?) 'index': i,
            },
        }),
      );
    } finally {
      if (!_closed && client != null) onActivity?.call(client, action, outcome);
      try {
        await resp.close();
      } on Object {
        /* disconnected client */
      }
    }
  }

  _ControlJob _job(Object? id) {
    final job = _jobs[id];
    if (job == null) throw const ControlError('unknown_job');
    requireControl(!job.revoked && _jobAllowed(job), 'permission_denied');
    return job;
  }

  Future<ControlMap> execute(String action, ControlMap args) async {
    requireControl(!_closed, 'closed');
    final revision = scopeRevision;
    Future<ControlMap> authorizedQuery(
      String name,
      ControlMap arguments,
    ) async {
      final result = await query(name, arguments);
      requireControl(!_closed && scopeRevision == revision, 'scope_changed');
      return result;
    }

    final style = permissions?.contains('style') == true;
    final step = action == 'style_step';
    if (action.startsWith('style_')) {
      requireControl(
        style && permissions!.contains('generate'),
        'permission_denied',
      );
      switch (action) {
        case 'style_start':
          _loop.begin(args, remaining);
        case 'style_pause':
          _loop.agentPause = true;
        case 'style_resume':
          requireControl(!_loop.desktopPause, 'desktop_paused');
          _loop.agentPause = false;
        case 'style_finish':
          _loop.reason ??= 'finished';
        case 'style_status':
          break;
        case 'style_preview':
          _loop.available();
          final j = _job(args['job']);
          requireControl(
            j.state == 'completed' && j.thumbnail != null,
            'preview_unavailable',
          );
          j.viewed = true;
          return {
            'job': args['job'],
            'mime': 'image/jpeg',
            'data': j.thumbnail,
          };
        case 'style_review':
          requireControl(_job(args['job']).viewed, 'preview_required');
          _loop.review(args);
        case 'style_step':
          _loop.available();
          requireControl(_loop.goal != null, 'start_required');
          requireControl(
            !args.containsKey('seed') || args['seed'] == _loop.seed,
            'seed_locked',
          );
          args = {...args, 'seed': _loop.seed};
          action = 'generate';
        default:
          throw const ControlError('unknown_action');
      }
      if (!step) return _loop.status();
    }
    requireControl(
      !style || action != 'generate' || step,
      'style_step_required',
    );
    if (const {'knowledge', 'research', 'annotate'}.contains(action)) {
      requireControl(canResearch(action), 'permission_denied');
      return authorizedQuery(action, args);
    }
    if (permissions != null &&
        const {
          'models',
          'workflows',
          'loras',
          'combinations',
          'generate',
        }.contains(action)) {
      requireControl(permissions!.contains(action), 'permission_denied');
    }
    switch (action) {
      case 'status':
        return {
          ...await authorizedQuery(action, args),
          'scope_revision': scopeRevision,
          'budget': budget,
          'remaining': remaining,
          'api': 1,
          if (permissions != null) 'permissions': permissions!.toList(),
        };
      case 'workflows':
      case 'models':
      case 'loras':
      case 'combinations':
        return authorizedQuery(action, args);
      case 'generate':
        final key = args['request_id'];
        requireControl(
          key is String && RegExp(r'^[A-Za-z0-9_-]{8,80}$').hasMatch(key),
          'request_id_required',
        );
        final fingerprint = sha256
            .convert(utf8.encode(jsonEncode(_canonical(args))))
            .toString();
        final previous = _requests[key];
        if (previous != null) {
          requireControl(
            previous.fingerprint == fingerprint,
            'request_id_conflict',
          );
          return _job(previous.id).describe(previous.id);
        }
        requireControl(
          remaining > 0,
          'generation_not_authorized_or_budget_exhausted',
        );
        if (step) {
          requireControl(!_loop.pending, 'review_required');
          requireControl(
            _loop.rounds.length < _loop.limit,
            'experiment_finished',
          );
        }
        requireControl(!_preparing, 'generation_preparing');
        late final ControlPlan plan;
        _preparing = true;
        try {
          final prepared = prepare(args);
          plan = prepared is Future<ControlPlan> ? await prepared : prepared;
          requireControl(
            !_closed && scopeRevision == revision,
            'scope_changed',
          );
          requireControl(
            remaining > 0,
            'generation_not_authorized_or_budget_exhausted',
          );
          if (step) {
            _loop.available();
            requireControl(
              !_loop.pending && args['seed'] == _loop.seed,
              'scope_changed',
            );
          }
        } finally {
          _preparing = false;
        }
        final rng = Random.secure();
        final id = base64Url.encode(List.generate(18, (_) => rng.nextInt(256)));
        final run = plan.start();
        remaining--;
        _spent++;
        final job = _ControlJob(plan.settings)..cancel = run.cancel;
        _jobs[id] = job;
        if (step) _loop.rounds.add({'job': id});
        _requests[key as String] = (fingerprint: fingerprint, id: id);
        unawaited(
          run.done
              .then<void>(
                (ms) {
                  job.duration = ms;
                  job.state = ms != null
                      ? 'completed'
                      : job.state == 'cancelling'
                      ? 'cancelled'
                      : 'failed';
                },
                onError: (Object error) {
                  job.state = 'failed';
                  if (error is ControlPreflightFailure) {
                    _spent--;
                    remaining = max(0, _budget - _spent);
                    job.state = error.cancelled ? 'cancelled' : 'failed';
                    job.error = error.cancelled
                        ? 'cancelled_before_submission'
                        : 'generation_rejected_before_submission';
                  }
                },
              )
              .whenComplete(() {
                job.cancel = null;
                if (step && !_closed && !job.revoked && _jobAllowed(job)) {
                  if (job.state == 'completed') job.thumbnail = run.preview();
                  if (job.thumbnail == null) _loop.reason ??= 'failed';
                  onActivity?.call('UI', 'style_step', job.state);
                }
              }),
        );
        return job.describe(id);
      case 'jobs_status':
      case 'jobs_result':
      case 'jobs_cancel':
        final job = _job(args['job']);
        if (action == 'jobs_cancel' && job.state == 'running') {
          job.cancel?.call();
          job.state = 'cancelling';
        }
        return {
          ...job.describe(args['job'] as String),
          if (action == 'jobs_result')
            'settings': {
              for (final e in job.settings.entries)
                if (!e.key.startsWith('_')) e.key: e.value,
            },
        };
      case 'compare':
        final a = _job(args['a']), b = _job(args['b']);
        requireControl(
          a.state == 'completed' && b.state == 'completed',
          'jobs_not_completed',
        );
        return {
          'rows': [
            for (final key in {...a.settings.keys, ...b.settings.keys})
              if (!key.startsWith('_') &&
                  (args['diff_only'] != true ||
                      jsonEncode(a.settings[key]) !=
                          jsonEncode(b.settings[key])))
                {'field': key, 'a': a.settings[key], 'b': b.settings[key]},
          ],
        };
      default:
        throw const ControlError('unknown_action');
    }
  }
}
