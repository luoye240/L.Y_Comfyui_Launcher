import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

/// An explicitly enabled local Windows profile for the current installation.
/// Host process pipes are private; no token is passed as an argument or logged.
class WorkbenchDshBridge {
  WorkbenchDshBridge({String? helper})
    : _helper =
          helper ??
          p.join(
            p.dirname(Platform.resolvedExecutable),
            'tools',
            'ly',
            'ly-pair.ps1',
          );

  final String _helper;
  String? _session;
  Future<void> _tail = Future<void>.value();
  bool get _available => Platform.isWindows && File(_helper).existsSync();

  Future<T> _serial<T>(Future<T> Function() op) {
    final f = _tail.then((_) => op());
    _tail = f.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return f;
  }

  Future<Map<String, dynamic>> _invoke(
    String action, [
    Map<String, Object?>? body,
  ]) async {
    final systemRoot = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    final pwsh = p.join(
      systemRoot,
      'System32',
      'WindowsPowerShell',
      'v1.0',
      'powershell.exe',
    );
    Process? process;
    try {
      process = await Process.start(pwsh, [
        '-NoLogo',
        '-NoProfile',
        '-NonInteractive',
        '-File',
        _helper,
        action,
      ], runInShell: false);
      final proc = process;
      final out = proc.stdout.transform(utf8.decoder).join();
      final err = proc.stderr.drain<void>();
      final results = await (() async {
        if (body != null) {
          proc.stdin.write(jsonEncode(body));
        }
        await proc.stdin.close();
        final exit = await proc.exitCode;
        final text = await out;
        await err;
        final map = jsonDecode(text.trim());
        if (exit != 0 || map is! Map<String, dynamic> || map['ok'] != true) {
          throw StateError('bridge_unavailable');
        }
        return map;
      })().timeout(const Duration(seconds: 12));
      return results;
    } on Object {
      process?.kill();
      throw StateError('bridge_unavailable');
    }
  }

  Future<bool> isPaired() => _serial(() async {
    if (!_available) return false;
    try {
      return (await _invoke('paired'))['paired'] == true;
    } on Object {
      return false;
    }
  });

  Future<void> pair() => _serial(() async {
    if (!_available) throw StateError('bridge_not_installed');
    await _invoke('pair');
  });

  Future<void> publish({required int port, required String token}) =>
      _serial(() async {
        if (!_available) return;
        if (port < 1 ||
            port > 65535 ||
            !RegExp(r'^[!-~]{32,256}$').hasMatch(token)) {
          throw StateError('bridge_invalid_session');
        }
        final rng = Random.secure();
        final tag = List.generate(
          16,
          (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
        final result = await _invoke('publish', {
          'port': port,
          'token': token,
          'owner': pid,
          'session': tag,
        });
        _session = result['paired'] == true ? tag : null;
      });

  Future<void> deactivate() => _serial(() async {
    final tag = _session;
    _session = null;
    if (tag != null && _available) await _invoke('clear', {'session': tag});
  });

  Future<void> unpair() => _serial(() async {
    _session = null;
    if (_available) await _invoke('unpair');
  });
}
