import 'dart:convert';
import 'dart:io';

/// OpenAI-compatible streaming model fixture used by the real Pi host.
class ComfyUIAgentModelFixture {
  ComfyUIAgentModelFixture._(this.server);

  final HttpServer server;
  final requests = <Map<String, dynamic>>[];
  final toolResults = <String>[];
  Map<String, Object>? workflowMapping;
  int? workflowMappingStatus;
  String? workflowMappingResponse;
  static const key = 'workbench-fixture-key-synthetic';
  String get url => 'http://127.0.0.1:${server.port}/v1';

  static Future<ComfyUIAgentModelFixture> start() async {
    // Node Fetch excludes a short list of well-known ports.
    for (var attempt = 0; attempt < 20; attempt++) {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      if (!const {
        1719,
        1720,
        1723,
        2049,
        3659,
        4045,
        4190,
        5060,
        5061,
        6000,
        6566,
        6665,
        6666,
        6667,
        6668,
        6669,
        6679,
        6697,
        10080,
      }.contains(server.port)) {
        final fixture = ComfyUIAgentModelFixture._(server);
        server.listen(fixture._handle);
        return fixture;
      }
      await server.close(force: true);
    }
    throw StateError('No Fetch-compatible loopback port');
  }

  Future<void> close() => server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    final authorized =
        request.headers.value(HttpHeaders.authorizationHeader) == 'Bearer $key';
    if (request.uri.path == '/v1/models' && request.method == 'GET') {
      response.statusCode = authorized ? 200 : 401;
      response.headers.contentType = ContentType.json;
      response.write(
        jsonEncode({
          'data': [
            if (authorized) {'id': 'fixture-model'},
          ],
        }),
      );
      await response.close();
      return;
    }
    if (request.uri.path != '/v1/chat/completions' ||
        request.method != 'POST') {
      response.statusCode = 404;
      await response.close();
      return;
    }
    final body =
        jsonDecode(await utf8.decoder.bind(request).join())
            as Map<String, dynamic>;
    requests.add(body);
    final messages = (body['messages'] as List).cast<Map>();
    final last = messages.last;
    final input = messages
        .lastWhere((item) => item['role'] == 'user')['content']
        .toString();
    if (!authorized || input.contains('unauthorized')) {
      response.statusCode = 401;
      response.write('Invalid token');
      await response.close();
      return;
    }
    final billingStatus = switch (input) {
      _ when input.contains('fixture payment required') => 402,
      _ when input.contains('fixture rate limited') => 429,
      _ => null,
    };
    if (billingStatus != null) {
      response.statusCode = billingStatus;
      response.write('Synthetic provider error');
      await response.close();
      return;
    }
    if (input == 'slow fixture request') {
      await response.done;
      return;
    }
    if (body['stream'] == false && workflowMappingStatus != null) {
      response.statusCode = workflowMappingStatus!;
      response.write('Synthetic mapping request failed');
      await response.close();
      return;
    }
    if (body['stream'] == false &&
        (workflowMapping != null || workflowMappingResponse != null)) {
      response.headers.contentType = ContentType.json;
      response.write(
        jsonEncode({
          'choices': [
            {
              'message': {
                'content':
                    workflowMappingResponse ?? jsonEncode(workflowMapping),
              },
            },
          ],
        }),
      );
      await response.close();
      return;
    }
    response.headers.contentType = ContentType('text', 'event-stream');
    final toolAnswer = last['role'] == 'tool';
    if (toolAnswer) toolResults.add(last['content'].toString());
    final name = input.contains('status')
        ? 'comfyui_task_status'
        : 'comfyui_prepare_draft';
    final arguments = input.contains('status')
        ? <String, Object>{}
        : {
            'positive': 'a mountain observatory, fine anime scenery',
            'negative': 'text, watermark',
            if (input.contains('overwrite')) 'loras': <String>[],
          };
    final delta = {
      'role': 'assistant',
      if (toolAnswer)
        'content': input.contains('status')
            ? 'Status received.'
            : 'Review the draft.'
      else
        'tool_calls': [
          {
            'id': 'call_${requests.length}',
            'index': 0,
            'type': 'function',
            'function': {'name': name, 'arguments': jsonEncode(arguments)},
          },
        ],
    };
    response.write(
      'data: ${jsonEncode({
        'id': 'fixture',
        'object': 'chat.completion.chunk',
        'model': 'fixture-model',
        'choices': [
          {'index': 0, 'delta': delta, 'finish_reason': toolAnswer ? 'stop' : 'tool_calls'},
        ],
        'usage': {'prompt_tokens': 20, 'completion_tokens': 8, 'total_tokens': 28},
      })}\n\ndata: [DONE]\n\n',
    );
    await response.close();
  }
}
