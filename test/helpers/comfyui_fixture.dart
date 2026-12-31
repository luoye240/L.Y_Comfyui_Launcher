import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;

Future<void> showWorkbenchGalleryCount(WidgetTester tester) async {
  final count = find.byKey(const ValueKey('workbench-gallery-count'));
  if (count.evaluate().isNotEmpty) return;
  await tester.tap(find.byKey(const ValueKey('workbench-toggle-navigation')));
  await tester.pump();
}

/// Minimal loopback fixture implementing the native API and WebSocket messages.
class ComfyUITestFixture {
  ComfyUITestFixture(this.http);

  static Future<ComfyUITestFixture> start() async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fixture = ComfyUITestFixture(http);
    http.listen((request) async {
      try {
        await fixture._handle(request);
      } catch (error, stack) {
        Zone.current.handleUncaughtError(error, stack);
      }
    });
    return fixture;
  }

  final HttpServer http;
  String get url => 'http://127.0.0.1:${http.port}';
  String version = '0.46.2';
  bool failStats = false;
  Future<void> Function()? beforeStats;
  Future<void> Function()? beforeHistory;
  bool dropSubmitResponse = false;
  bool failHistory = false;
  int viewFailures = 0;
  List<int> png = image.encodePng(image.Image(width: 64, height: 64));
  final loraMetadata = <Map<String, Object>>[];
  Future<void> Function(String id, String client)? onSubmit;
  bool Function(String id)? onCancel;
  void Function(String id)? beforePendingDelete;
  final sockets = <String, WebSocket>{};
  final posts = <Map<String, dynamic>>[];
  final uploadBodies = <String>[];
  final uploadedNames = <String>[];
  int? failUploadAt;
  final imageRequests = <String>[];
  final cancellations = <String>[];
  final pendingDeletes = <String>[];
  int globalInterrupts = 0;
  final pending = <String>{};
  final running = <String>{};
  final history = <String, Object>{};
  final definitions = <String, Map<String, dynamic>>{};
  final nodes = <String, Map<String, dynamic>>{
    'CheckpointLoaderSimple': {
      'ckpt_name': [
        ['base.safetensors'],
      ],
    },
    'UNETLoader': {
      'unet_name': [
        ['anima_baseV10.safetensors'],
      ],
      'weight_dtype': [
        ['default'],
      ],
    },
    'CLIPLoader': {
      'clip_name': [
        ['qwen_3_06b_base.safetensors'],
      ],
      'type': [
        ['stable_diffusion'],
      ],
    },
    'VAELoader': {
      'vae_name': [
        ['qwen_image_vae.safetensors'],
      ],
    },
    'LoraLoader': {
      'lora_name': [
        [
          'first.safetensors',
          'second.safetensors',
          'anima-base-1-masterpiece-v51.safetensors',
        ],
      ],
    },
    'KSampler': {
      'sampler_name': [
        ['euler'],
      ],
      'scheduler': [
        ['normal'],
      ],
    },
    'CLIPTextEncode': {},
    'EmptyLatentImage': {},
    'VAEDecode': {},
    'SaveImage': {},
  };

  void event(
    String client,
    String type,
    String id, [
    Map<String, Object?> data = const {},
  ]) {
    sockets[client]!.add(
      jsonEncode({
        'type': type,
        'data': {'prompt_id': id, ...data},
      }),
    );
  }

  void markRunning(String id) {
    pending.remove(id);
    running.add(id);
  }

  void preview(String client, {String? promptId}) {
    final header = ByteData(8);
    final metadata = promptId == null
        ? null
        : utf8.encode(
            jsonEncode({'prompt_id': promptId, 'image_type': 'image/png'}),
          );
    header.setUint32(0, metadata == null ? 1 : 4);
    header.setUint32(4, metadata?.length ?? 2);
    sockets[client]!.add([
      ...header.buffer.asUint8List(),
      ...?metadata,
      ...png,
    ]);
  }

  void complete(String id, {bool interrupted = false}) {
    pending.remove(id);
    running.remove(id);
    history[id] = {
      'status': {
        'status_str': interrupted ? 'error' : 'success',
        'completed': !interrupted,
        'messages': [
          [
            interrupted ? 'execution_interrupted' : 'execution_success',
            {'prompt_id': id},
          ],
        ],
      },
      'outputs': {
        if (!interrupted)
          '7': {
            'images': [
              {
                'filename': 'image.png',
                'subfolder': 'fixture',
                'type': 'output',
              },
            ],
          },
        '99': {
          'images': [
            {'filename': 'preview.png', 'type': 'temp'},
          ],
        },
      },
    };
  }

  Future<void> close() async {
    for (final socket in sockets.values) {
      await socket.close();
    }
    await http.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path;
    final response = request.response;
    Future<void> json(Object value, {int status = 200}) async {
      response.statusCode = status;
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(value));
      await response.close();
    }

    if (path == '/ws') {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((_) {});
      sockets[request.uri.queryParameters['clientId']!] = socket;
    } else if (path == '/system_stats') {
      await beforeStats?.call();
      if (failStats) {
        await json({'error': 'fixture offline'}, status: 503);
      } else {
        await json({
          'system': {'comfyui_version': version},
        });
      }
    } else if (path == '/api/lm/loras/list') {
      await json({'items': loraMetadata, 'total_pages': 1});
    } else if (path.startsWith('/api/lm/preview/')) {
      response.headers.contentType = ContentType('image', 'png');
      response.add(png);
      await response.close();
    } else if (path.startsWith('/object_info/')) {
      final node = request.uri.pathSegments.last;
      await json({
        if (definitions[node] case final definition?)
          node: definition
        else if (nodes.containsKey(node))
          node: {
            'input': {'required': nodes[node]},
          },
      });
    } else if (request.method == 'POST' && path == '/upload/image') {
      uploadBodies.add(await latin1.decoder.bind(request).join());
      if (failUploadAt == uploadBodies.length) {
        await json({'error': 'fixture upload failed'}, status: 503);
        return;
      }
      final name = 'server-reference-${uploadBodies.length}.png';
      uploadedNames.add(name);
      nodes['LoadImage'] = {
        'image': [uploadedNames.toList()],
      };
      await json({'name': name, 'subfolder': '', 'type': 'input'});
    } else if (request.method == 'POST' && path == '/prompt') {
      final post =
          jsonDecode(await utf8.decoder.bind(request).join())
              as Map<String, dynamic>;
      posts.add(post);
      final id = post['prompt_id'] as String? ?? 'server-${posts.length}';
      pending.add(id);
      await onSubmit?.call(id, post['client_id'] as String);
      if (dropSubmitResponse) {
        final socket = await response.detachSocket(writeHeaders: false);
        socket.destroy();
      } else {
        await json({'prompt_id': id, 'number': posts.length});
      }
    } else if (path.startsWith('/history/')) {
      await beforeHistory?.call();
      final id = request.uri.pathSegments.last;
      if (failHistory) {
        await json({'error': 'offline'}, status: 503);
      } else {
        await json({if (history.containsKey(id)) id: history[id]});
      }
    } else if (path == '/queue' && request.method == 'GET') {
      await json({
        'queue_running': [
          for (final id in running) [0, id],
        ],
        'queue_pending': [
          for (final id in pending) [0, id],
        ],
      });
    } else if (path == '/queue' && request.method == 'POST') {
      final payload =
          jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      expect(payload.keys, ['delete']);
      final ids = (payload['delete'] as List).cast<String>();
      pendingDeletes.addAll(ids);
      ids.forEach(beforePendingDelete ?? (_) {});
      pending.removeAll(ids);
      await json({});
    } else if (path.startsWith('/api/jobs/') && path.endsWith('/cancel')) {
      final id = request.uri.pathSegments[2];
      cancellations.add(id);
      bool cancel() {
        if (pending.remove(id)) return true;
        if (!running.contains(id)) return false;
        complete(id, interrupted: true);
        return true;
      }

      await json({'cancelled': onCancel?.call(id) ?? cancel()});
    } else if (path == '/interrupt') {
      globalInterrupts++;
      await json({});
    } else if (path == '/view') {
      final params = request.uri.queryParameters;
      imageRequests.add(params['filename']!);
      expect(params['type'], 'output');
      expect(params['subfolder'], 'fixture');
      if (viewFailures > 0) {
        viewFailures--;
        await json({'error': 'retry image download'}, status: 503);
        return;
      }
      response.headers.contentType = ContentType('image', 'png');
      response.add(png);
      await response.close();
    } else {
      await json({}, status: 404);
    }
  }
}
