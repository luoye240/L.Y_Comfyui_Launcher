import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/data/services/comfyui_agent_model_store.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/data/services/metadata/unified_metadata_parser.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_frontend_converter.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench_ui.dart';

import '../../helpers/comfyui_fixture.dart';
import '../../helpers/comfyui_agent_model_fixture.dart';

class _LocalHttp extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Windows cleanup falls back to the actual native environment ID',
    () async {
      const id = 'native-environment';
      const channel = MethodChannel(
        'com.pichillilorenzo/flutter_webview_environment_$id',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await disposeComfyUIConversionEnvironment(
        id,
        () async => throw MissingPluginException(),
      );
      expect(calls, ['dispose']);
    },
  );

  for (final extension in ['json', 'png']) {
    testWidgets(
      'an editor workflow from $extension survives restart and submits its edited branch',
      (tester) async {
        HttpOverrides.global = _LocalHttp();
        FlutterSecureStorage.setMockInitialValues({});
        tester.view.physicalSize = const Size(1440, 1050);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(() => HttpOverrides.global = null);
        final directory = Directory.systemTemp.createTempSync(
          'import-workbench-',
        );
        final server = (await tester.runAsync(ComfyUITestFixture.start))!;
        final model = (await tester.runAsync(ComfyUIAgentModelFixture.start))!;
        final mapping = {
          'positive': {
            'node': 2,
            'input': 'text',
            'reason': 'Upstream positive encoding.',
          },
          'seed': {
            'node': '#5',
            'input': 'seed',
            'reason': 'Main sampler seed.',
          },
          'negative': {
            'node': 'missing',
            'input': 'text',
            'reason': 'Unverified node.',
          },
        };
        server.png = image.encodePng(image.Image(width: 512, height: 512));
        const workflow = '{"nodes":[{"id":1}],"links":[],"version":0.4}';
        final source = utf8.encode(workflow);
        final library = ComfyUIWorkbenchStore(
          Directory('${directory.path}/data'),
          defaultServerUrl: server.url,
        );
        final models = ComfyUIAgentModelStore(library.directory);
        await tester.runAsync(
          () => models.save(
            ComfyUIAgentModelSettings.validated(model.url, 'fixture-model'),
            ComfyUIAgentModelFixture.key,
          ),
        );
        final graph = ComfyUITextToImage.build(
          ComfyUITextToImageParameters(
            anima: const ComfyUIAnimaModels(
              diffusionModel: 'anima_baseV10.safetensors',
              textEncoder: 'qwen_3_06b_base.safetensors',
              vae: 'qwen_image_vae.safetensors',
            ),
            positive: 'original positive',
            negative: 'original negative',
            seed: 123,
            width: 512,
            height: 512,
            loras: const [
              ComfyUILora(
                name: 'first.safetensors',
                modelStrength: 0.7,
                clipStrength: 0,
              ),
            ],
          ),
        );
        final dropped = File('${directory.path}/fixture-anima.$extension');
        dropped.writeAsBytesSync(
          extension == 'json'
              ? source
              : UnifiedMetadataParser.embedPngTextFields(
                  image.encodePng(image.Image(width: 2, height: 2)),
                  {'workflow': workflow, 'prompt': jsonEncode(graph)},
                ),
        );
        final droppedBytes = dropped.readAsBytesSync();

        final key = GlobalKey<ComfyUIWorkbenchState>();
        var conversions = 0;
        addTearDown(() async {
          await model.close();
          await server.close();
          try {
            await directory.delete(recursive: true);
          } on FileSystemException catch (error) {
            if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
            debugPrint('Windows PNG fixture retained in ${directory.path}');
          }
        });

        Future<void> until(bool Function() ready) async {
          final deadline = DateTime.now().add(const Duration(seconds: 15));
          while (!ready() && DateTime.now().isBefore(deadline)) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 25)),
            );
            await tester.pump(const Duration(milliseconds: 25));
          }
          expect(ready(), isTrue);
        }

        Finder widget(String name) => find.byKey(ValueKey('workbench-$name'));
        Future<void> open() async {
          await tester.pumpWidget(
            ComfyUIWorkbenchApp(
              store: library,
              workbenchKey: key,
              locale: const Locale('en'),
              frontendConverter: (address, directory, data) async {
                conversions++;
                expect(address, server.url);
                expect(data, utf8.decode(source));
                return graph;
              },
            ),
          );
          await until(
            () => find
                .byTooltip('ComfyUI · Connected · 0.46.2')
                .evaluate()
                .isNotEmpty,
          );
        }

        await open();
        if (extension == 'png') {
          final png = image.encodePng(image.Image(width: 2, height: 2));
          final picture = File('${directory.path}/plain.png')
            ..writeAsBytesSync(png);
          await tester.runAsync(
            () => key.currentState!.importDroppedWorkflows([picture.uri]),
          );
          await tester.pump();
          expect(
            find.textContaining('This image has no embedded ComfyUI workflow'),
            findsOneWidget,
          );
          expect((await tester.runAsync(library.loadWorkflows)), isEmpty);

          final fallback = File('${directory.path}/fallback.png')
            ..writeAsBytesSync(
              UnifiedMetadataParser.embedPngTextFields(png, {
                'workflow': '{',
                'prompt': jsonEncode(graph),
              }),
            );
          await tester.runAsync(() async {
            unawaited(key.currentState!.importDroppedWorkflows([fallback.uri]));
          });
          await until(() => widget('workflow-save').evaluate().isNotEmpty);
          expect(conversions, 0);
          await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
          await until(
            () =>
                widget('workflow-save').evaluate().isEmpty &&
                tester
                        .widget<IconButton>(widget('import-workflow'))
                        .onPressed !=
                    null,
          );
          expect((await tester.runAsync(library.loadWorkflows)), isEmpty);
          expect(server.posts, isEmpty);
        }
        await tester.runAsync(() async {
          unawaited(key.currentState!.importDroppedWorkflows([dropped.uri]));
        });
        await until(() => widget('workflow-save').evaluate().isNotEmpty);
        expect(server.posts, isEmpty);
        final match = find.text('Ask Agent to match each field');
        for (final (status, message) in [
          (429, 'Model API rate limit (HTTP 429). Wait before trying again.'),
          (
            402,
            'Model API payment required (HTTP 402). Check the provider balance or billing.',
          ),
        ]) {
          model.workflowMappingStatus = status;
          await tester.tap(match);
          await until(() => find.text(message).evaluate().isNotEmpty);
        }
        model.workflowMappingStatus = null;
        model.workflowMappingResponse = 'an incomplete mapping';
        await tester.tap(match);
        await until(
          () => find
              .text(
                'The model replied without a readable mapping. Retry the mapping or select fields manually.',
              )
              .evaluate()
              .isNotEmpty,
        );
        model.workflowMappingResponse =
            '<think>Inspect the graph.</think>\n```JSON\n${jsonEncode(mapping)}\n```';
        await tester.tap(match);
        await until(
          () =>
              find.text('Review the suggested mappings.').evaluate().isNotEmpty,
        );
        expect(find.text('Upstream positive encoding.'), findsOneWidget);
        expect(model.requests, hasLength(4));
        final modelRequest = jsonEncode(model.requests.last);
        expect(modelRequest, contains('conditioning paths'));
        expect(modelRequest, contains('CLIPTextEncode'));
        expect(modelRequest, isNot(contains('original positive')));
        final messages = model.requests.last['messages'] as List;
        final context = jsonDecode(messages.last['content'] as String) as Map;
        expect(
          (context['nodes'] as List).every(
            (node) =>
                node is Map &&
                !node.containsKey('title') &&
                !node.containsKey('description'),
          ),
          isTrue,
        );
        expect(
          tester.widget<FilledButton>(widget('workflow-save')).onPressed,
          isNotNull,
        );
        await tester.tap(widget('workflow-save'));
        final settingsFile = File('${library.directory.path}/settings.json');
        await until(
          () => settingsFile.readAsStringSync().contains('selected_workflow'),
        );
        expect(conversions, 1);
        expect(dropped.readAsBytesSync(), orderedEquals(droppedBytes));
        final stored = (await tester.runAsync(library.loadWorkflows))!.single;
        expect(stored.original, orderedEquals(source));
        expect(stored.template.workflowJson, graph);
        expect(stored.template.parameterSlots.map((slot) => slot.id), [
          'positive',
          'seed',
        ]);
        expect(server.posts, isEmpty);

        await tester.pumpWidget(const SizedBox.shrink());
        await open();
        expect(find.text('fixture-anima · v1'), findsOneWidget);
        await tester.enterText(widget('positive'), 'changed after restart');
        await tester.tap(widget('sampling-toggle'));
        await tester.pumpAndSettle();
        final seed = find.descendant(
          of: find.ancestor(
            of: find.text('Fixed seed'),
            matching: find.byType(WorkbenchLabeledField),
          ),
          matching: find.byType(TextField),
        );
        await tester.enterText(seed, '5678');
        await tester.tap(widget('generate'));
        await until(() => server.posts.length == 1);
        final post = server.posts.single;
        final queued = post['prompt'] as Map<String, dynamic>;
        expect(queued['2']['inputs']['text'], 'changed after restart');
        expect(queued['5']['inputs']['seed'], 5678);
        expect(queued['10'], graph['10']);
        expect(queued['7'], graph['7']);
        await tester.runAsync(
          () async => server.complete(post['prompt_id'] as String),
        );
        await showWorkbenchGalleryCount(tester);
        await until(
          () => tester.widget<Text>(widget('gallery-count')).data == '1',
        );
        final record = library.taskDirectory
            .listSync(recursive: true)
            .whereType<File>()
            .singleWhere((entry) => entry.path.endsWith('task.json'));
        final saved = ComfyUIGenerationRecord.fromJson(
          jsonDecode(record.readAsStringSync()),
        );
        expect(saved.templateId, stored.template.id);
        expect(saved.templateVersion, '1');
        expect(
          saved.parameters.importedWorkflow!.outputSlots.single.nodeId,
          '7',
        );
        expect(saved.parameters.seed, 5678);
        expect(ComfyUITextToImage.build(saved.parameters), queued);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 6));
      },
    );
  }
}
