import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path/path.dart' as p;

import '../../../core/comfyui/comfyui_workflow_import.dart';

typedef ComfyUIFrontendConverter =
    Future<Map<String, dynamic>> Function(
      String address,
      Directory directory,
      String source,
    );

Future<Map<String, dynamic>> convertComfyUIEditorWorkflow(
  String address,
  Directory directory,
  String source,
) async {
  final endpoint = Uri.parse('${address.replaceFirst(RegExp(r'/+$'), '')}/');
  if (!Platform.isWindows ||
      !const {'127.0.0.1', 'localhost', '::1'}.contains(endpoint.host)) {
    throw const FormatException(
      'Editor JSON conversion requires the local Windows ComfyUI frontend. Export API JSON on your ComfyUI instance.',
    );
  }
  final environment = await WebViewEnvironment.create(
    settings: WebViewEnvironmentSettings(
      userDataFolder: p.join(directory.absolute.path, 'workflow-webview'),
      additionalBrowserArguments:
          '--disable-sync --disable-background-networking',
    ),
  );
  final result = Completer<Map<String, dynamic>>();
  var reading = false;
  bool allowed(Uri? uri) =>
      uri != null &&
      uri.scheme == endpoint.scheme &&
      uri.host == endpoint.host &&
      uri.port == endpoint.port &&
      uri.userInfo.isEmpty;
  final view = HeadlessInAppWebView(
    webViewEnvironment: environment,
    initialSize: const Size(1024, 700),
    initialUrlRequest: URLRequest(url: WebUri(endpoint.toString())),
    initialSettings: InAppWebViewSettings(
      javaScriptEnabled: true,
      useShouldInterceptRequest: true,
      useShouldOverrideUrlLoading: true,
      supportMultipleWindows: false,
    ),
    shouldOverrideUrlLoading: (_, navigation) async =>
        allowed(navigation.request.url)
        ? NavigationActionPolicy.ALLOW
        : NavigationActionPolicy.CANCEL,
    shouldInterceptRequest: (_, request) async {
      if (allowed(request.url) &&
          const {'GET', 'HEAD'}.contains(request.method?.toUpperCase())) {
        return null;
      }
      return WebResourceResponse(
        statusCode: 403,
        reasonPhrase: 'Read-only workflow conversion',
        contentType: 'text/plain',
      );
    },
    onLoadStop: (controller, url) async {
      if (reading || result.isCompleted || !allowed(url)) return;
      reading = true;
      try {
        final converted = await controller.callAsyncJavaScript(
          functionBody: comfyUIEditorConversionScript,
          arguments: {'source': source, 'base': endpoint.toString()},
        );
        final value = converted?.value;
        if (value is! String) {
          throw const FormatException(
            'The local frontend did not return an API graph.',
          );
        }
        final graph = jsonDecode(value) as Map<String, dynamic>;
        if (graph['error'] case final String reason) {
          throw FormatException(reason);
        }
        verifyComfyUIGraph(graph);
        if (!result.isCompleted) result.complete(graph);
      } catch (error, stack) {
        if (!result.isCompleted) result.completeError(error, stack);
      }
    },
  );
  try {
    await view.run();
    return await result.future.timeout(
      const Duration(seconds: 60),
      onTimeout: () {
        throw const FormatException(
          'Local frontend conversion timed out. Export API JSON from ComfyUI and import that file.',
        );
      },
    );
  } finally {
    await _disposeConversionResource(view.dispose);
    await disposeComfyUIConversionEnvironment(
      environment.id,
      environment.dispose,
    );
  }
}

@visibleForTesting
Future<void> disposeComfyUIConversionEnvironment(
  String id,
  Future<void> Function() dispose,
) => _disposeConversionResource(() async {
  try {
    await dispose();
  } on MissingPluginException {
    // The Windows plugin constructs the Dart channel with the factory's id.
    // The native resource is registered under the returned id.
    await MethodChannel(
      'com.pichillilorenzo/flutter_webview_environment_$id',
    ).invokeMethod<void>('dispose');
  }
});

Future<void> _disposeConversionResource(Future<void> Function() dispose) async {
  try {
    await dispose();
  } on Exception catch (error) {
    debugPrint('Workflow converter cleanup: ${error.runtimeType}');
  }
}

// The same serializer is used by ComfyUI's API export. The graph is an
// argument, so its strings cannot turn into executable JavaScript here.
const comfyUIEditorConversionScript = r'''
try {
  const workflow = JSON.parse(source.replace(/^\uFEFF/, ''));
  let app;
  let readySince = 0;
  const deadline = Date.now() + 42000;
  while (Date.now() < deadline) {
    const current = globalThis.comfyAPI?.app?.app ?? globalThis.app;
    const liteGraph = globalThis.LiteGraph ?? globalThis.comfyAPI?.litegraph?.LiteGraph;
    const registry = liteGraph?.registered_node_types;
    // ComfyUI publishes the legacy globals after wiring its canvas store.
    // The module export and its canvas property appear earlier during setup.
    if (globalThis.app === current && globalThis.graph &&
        (!registry || Object.hasOwn(registry, 'KSampler')) &&
        current?.graph && current?.canvas && typeof current.loadGraphData === 'function' &&
        typeof current.graphToPrompt === 'function') {
      app = current;
      readySince ||= Date.now();
      const pending = !!registry && workflow.nodes.some(node =>
        node.mode !== 2 && node.mode !== 4 && node.type !== 'Note' &&
        node.type !== 'Reroute' && node.type !== 'PrimitiveNode' &&
        !(workflow.definitions?.subgraphs ?? []).some(graph => graph.id === node.type) &&
        !Object.hasOwn(registry, node.type));
      if (!pending || Date.now() - readySince >= 10000) break;
    }
    await new Promise(resolve => setTimeout(resolve, 250));
  }
  if (!app) throw new Error('This ComfyUI frontend did not initialize an exportable graph.');
  const loaded = await app.loadGraphData(workflow, true, false, null, { skipAssetScans: true });
  if (loaded === false) throw new Error('The ComfyUI frontend could not load this workflow.');
  const root = app.rootGraph ?? app.graph;
  const missing = (root._nodes ?? []).filter(node => node.has_errors && node.last_serialization &&
    node.mode !== 2 && node.mode !== 4);
  if (missing.length) throw new Error('Missing nodes: ' + missing.map(node => '#' + node.id + ' ' + node.type).join(', '));
  const converted = await app.graphToPrompt();
  if (!converted?.output || Object.keys(converted.output).length === 0) {
    throw new Error('The frontend returned an empty API workflow.');
  }
  return JSON.stringify(converted.output);
} catch (error) {
  return JSON.stringify({ error: String(error?.message ?? error) });
}
''';
