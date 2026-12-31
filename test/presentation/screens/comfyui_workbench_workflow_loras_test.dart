import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/core/comfyui/comfyui_text_to_image.dart';
import 'package:nai_launcher/core/comfyui/workflow_template.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';

import '../../helpers/comfyui_fixture.dart';

class _LocalHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..idleTimeout = Duration.zero;
}

Finder _key(String name) => find.byKey(ValueKey('workbench-$name'));

void main() {
  testWidgets(
    'dragging one workflow LoRA weight persists and keeps the other weight',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1050);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      HttpOverrides.global = _LocalHttp();
      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      for (final (folder, base) in [('art/ink', 'Anima'), ('photo', 'Flux')]) {
        server.loraMetadata.add({
          'folder': folder,
          'file_path': '/library/$folder/shared.safetensors',
          'file_name': 'shared',
          'model_name': 'Shared LoRA',
          'base_model': base,
          'preview_url': '/api/lm/preview/$base',
        });
      }
      final temp = Directory.systemTemp.createTempSync(
        'workbench-workflow-loras-',
      );
      final store = ComfyUIWorkbenchStore(temp, defaultServerUrl: server.url);
      addTearDown(() async {
        HttpOverrides.global = null;
        await server.close();
        try {
          await temp.delete(recursive: true);
        } on FileSystemException catch (error) {
          if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
        }
      });
      const template = WorkflowTemplate(
        id: 'workflow-12345678-1234-1234-1234-123456789abc',
        version: '1',
        name: 'LoRA test',
        description: '',
        workflowJson: {
          '1': {
            'class_type': 'CheckpointLoaderSimple',
            'inputs': {'ckpt_name': 'base.safetensors'},
          },
          '2': {
            'class_type': 'Lora Loader (LoraManager)',
            'inputs': {
              'model': ['1', 0],
              'clip': ['1', 1],
              'loras': {
                '__value__': [
                  {
                    'name': 'fixture-name',
                    'strength': .60,
                    'clipStrength': .4,
                    'active': true,
                  },
                  {
                    'name': 'locked-name',
                    'strength': .5,
                    'clipStrength': .2,
                    'active': false,
                    'locked': true,
                  },
                ],
              },
            },
          },
          '3': {
            'class_type': 'PreviewImage',
            'inputs': {
              'images': ['2', 0],
            },
          },
        },
        slots: [
          WorkflowSlot(
            id: 'output',
            direction: SlotDirection.output,
            dataType: SlotDataType.image,
            nodeId: '3',
            label: 'Output',
            nodeClass: 'PreviewImage',
          ),
        ],
      );
      await tester.runAsync(() async {
        await store.saveWorkflow(
          ComfyUIWorkbenchWorkflow(template, Uint8List.fromList([123, 125])),
        );
        await store.save(
          ComfyUIWorkbenchSettings(
            serverUrl: server.url,
            selectedWorkflow: comfyUIWorkflowKey(template),
          ),
        );
      });
      Future<void> ready() async {
        await tester.pumpWidget(
          ComfyUIWorkbenchApp(store: store, locale: const Locale('en')),
        );
        final connected = find.byTooltip('ComfyUI · Connected · 0.46.2');
        for (var i = 0; i < 200 && connected.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 25));
        }
        expect(connected, findsOneWidget);
        if (_key('open-generation-tab').evaluate().isNotEmpty) {
          await tester.tap(_key('open-generation-tab'));
          await tester.pumpAndSettle();
        }
        await tester.ensureVisible(_key('workflow-lora-model-2-0'));
        await tester.pump();
      }

      Future<void> flush() async {
        var flushed = false;
        store.flush().then((_) => flushed = true);
        for (var i = 0; i < 100 && !flushed; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }
        expect(flushed, isTrue, reason: 'the LoRA draft was written');
      }

      await ready();
      final model = _key('workflow-lora-model-2-0');
      final clip = _key('workflow-lora-clip-2-0');
      Finder weight(Finder row, String text) =>
          find.descendant(of: row, matching: find.text(text));
      expect(weight(model, '0.60'), findsOneWidget);
      expect(weight(clip, '0.40'), findsOneWidget);
      await tester.tap(_key('workflow-lora-link-2-0'));
      await tester.pump();
      await tester.drag(model, const Offset(20, 0));
      await tester.pump();
      expect(weight(model, '0.80'), findsOneWidget);
      expect(weight(clip, '0.40'), findsOneWidget);
      await flush();
      final edits = (await tester.runAsync(store.loadWorkflowLoraDraft))!.edits;
      expect(edits.single.model, closeTo(.8, 1e-10));

      final patched = ComfyUITextToImage.build(
        ComfyUITextToImageParameters(
          importedWorkflow: template,
          positive: 'example',
          seed: 1,
          workflowLoraEdits: edits,
        ),
      );
      final entries = patched['2']['inputs']['loras']['__value__'] as List;
      expect(entries.first['strength'], closeTo(.8, 1e-10));
      expect(entries.first['clipStrength'], .4);
      expect(entries.last['locked'], isTrue);
      expect(entries.last['active'], isFalse);

      final add = _key('add-lora');
      await tester.ensureVisible(add);
      await tester.tap(add);
      final modal = _key('lora-picker');
      final modelLabel = find.descendant(
        of: modal,
        matching: find.text('Anima'),
      );
      for (var i = 0; i < 100 && modelLabel.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 25));
      }
      expect(modelLabel, findsOneWidget);
      expect(
        find.descendant(of: modal, matching: find.text('Flux')),
        findsOneWidget,
      );
      await tester.tap(_key('lora-expand-art'));
      await tester.pump();
      await tester.tap(_key('lora-folder-art/ink'));
      await tester.pump();
      final ink = _key('lora-add-art/ink/shared.safetensors');
      expect(ink, findsOneWidget);
      expect(_key('lora-add-photo/shared.safetensors'), findsNothing);

      final cover = find
          .descendant(
            of: modal,
            matching: find.byWidgetPredicate(
              (widget) => widget is Stack && widget.fit == StackFit.expand,
            ),
          )
          .last;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(cover));
      await tester.pump();
      final hover = _key('lora-hover');
      expect(hover, findsOneWidget);
      expect(tester.getSize(hover), const Size(262.5, 437.5));
      await mouse.removePointer();
      tester.view.physicalSize = const Size(1280, 720);
      await tester.pump();
      await mouse.addPointer(location: tester.getCenter(cover));
      await tester.pump();
      expect(tester.getSize(hover), const Size(210, 350));
      await mouse.removePointer();
      await tester.tap(ink);
      await tester.pump();
      expect(modal, findsOneWidget);
      expect(tester.widget<OutlinedButton>(ink).onPressed, isNull);
      await tester.tap(_key('lora-folder-photo'));
      await tester.pump();
      await tester.tap(_key('lora-add-photo/shared.safetensors'));
      await tester.pump();
      await tester.tap(
        find.descendant(of: modal, matching: find.byTooltip('Close')),
      );
      await tester.pump(const Duration(milliseconds: 320));
      await flush();
      final saved = (await tester.runAsync(store.loadGenerationDraft))!;
      final snapshot = ComfyUITextToImageParameters.fromJson({
        ...saved['parameters'] as Map<String, dynamic>,
        'workflow_snapshot': {
          'manifest': template.toManifestJson(),
          'api': template.workflowJson,
        },
      });
      expect(snapshot.loras.map((item) => item.name), [
        'art/ink/shared.safetensors',
        'photo/shared.safetensors',
      ]);
      final output = ComfyUITextToImage.build(snapshot);
      final values = output['2']['inputs']['loras']['__value__'] as List;
      expect(values.skip(2).map((item) => item['name']), [
        'art/ink/shared',
        'photo/shared',
      ]);
      expect(
        template.workflowJson['2']['inputs']['loras']['__value__'],
        hasLength(2),
      );
      tester.view.physicalSize = const Size(1600, 1050);
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await ready();
      expect(weight(model, '0.80'), findsOneWidget);
      await tester.drag(model, const Offset(-20, 0));
      await tester.pump();
      expect(weight(model, '0.60'), findsOneWidget);
      expect(weight(clip, '0.40'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await flush();
      await tester.pump(const Duration(seconds: 20));
    },
  );

  testWidgets(
    'supports toggling/removing workflow LoRAs and per-node unified LoRA additions',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1050);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      HttpOverrides.global = _LocalHttp();
      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      (server.nodes['LoraLoader']!['lora_name'][0] as List)
        ..clear()
        ..addAll(<String>['alpha.safetensors', 'beta.safetensors']);
      final temp = Directory.systemTemp.createTempSync('workbench-moss-loras-');
      final store = ComfyUIWorkbenchStore(temp, defaultServerUrl: server.url);
      addTearDown(() async {
        HttpOverrides.global = null;
        await server.close();
        try {
          await temp.delete(recursive: true);
        } on FileSystemException catch (error) {
          if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
        }
      });
      const template = WorkflowTemplate(
        id: 'workflow-12345678-1234-1234-1234-123456789abd',
        version: '1',
        name: 'MOSS multi-node',
        description: '',
        workflowJson: {
          '1': {
            'class_type': 'CheckpointLoaderSimple',
            'inputs': {'ckpt_name': 'base.safetensors'},
          },
          '72': {
            'class_type': 'Lora Loader (LoraManager)',
            '_meta': {'title': 'Lora堆_1'},
            'inputs': {
              'model': ['1', 0],
              'clip': ['1', 1],
              'loras': {
                '__value__': [
                  {
                    'name': 'builtin-one',
                    'strength': 0.8,
                    'clipStrength': 0.6,
                    'active': true,
                  },
                ],
              },
            },
          },
          '243': {
            'class_type': 'Lora Loader (LoraManager)',
            '_meta': {'title': 'Lora堆_2'},
            'inputs': {
              'model': ['72', 0],
              'clip': ['72', 1],
              'loras': {'__value__': <Object>[]},
            },
          },
          '3': {
            'class_type': 'PreviewImage',
            'inputs': {
              'images': ['243', 0],
            },
          },
        },
        slots: [
          WorkflowSlot(
            id: 'output',
            direction: SlotDirection.output,
            dataType: SlotDataType.image,
            nodeId: '3',
            label: 'Output',
            nodeClass: 'PreviewImage',
          ),
        ],
      );
      await tester.runAsync(() async {
        await store.saveWorkflow(
          ComfyUIWorkbenchWorkflow(template, Uint8List.fromList([123, 125])),
        );
        await store.save(
          ComfyUIWorkbenchSettings(
            serverUrl: server.url,
            selectedWorkflow: comfyUIWorkflowKey(template),
          ),
        );
      });

      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('en')),
      );
      final connected = find.byTooltip('ComfyUI · Connected · 0.46.2');
      for (var i = 0; i < 200 && connected.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 25));
      }
      expect(connected, findsOneWidget);
      await tester.tap(_key('open-generation-tab'));
      await tester.pumpAndSettle();
      expect(find.text('#72 · Lora堆_1'), findsOneWidget);
      expect(find.text('#243 · Lora堆_2'), findsOneWidget);
      expect(_key('add-lora-72'), findsOneWidget);
      expect(_key('add-lora-243'), findsOneWidget);

      await tester.ensureVisible(_key('add-lora-72'));
      await tester.tap(_key('add-lora-72'));
      await tester.pumpAndSettle();
      final dropdown = tester.widget<DropdownButtonFormField<String>>(
        _key('lora-target'),
      );
      expect(dropdown.initialValue, '72');
      await tester.tap(_key('lora-add-alpha.safetensors'));
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: _key('lora-picker'),
          matching: find.byTooltip('Close'),
        ),
      );
      await tester.pumpAndSettle();

      // Added LoRA renders in the unified compact style (no legacy TextField box).
      expect(find.text('alpha'), findsOneWidget);
      expect(find.text('alpha.safetensors'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == 'Model weight',
        ),
        findsNothing,
      );

      Future<void> flush() async {
        var flushed = false;
        store.flush().then((_) => flushed = true);
        for (var i = 0; i < 100 && !flushed; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
        }
        expect(flushed, isTrue);
      }

      // Toggle workflow-native LoRA inactive then remove it.
      await tester.ensureVisible(_key('workflow-lora-toggle-72-0'));
      await tester.tap(_key('workflow-lora-toggle-72-0'));
      await tester.pump();
      await flush();
      var draftEdits = (await tester.runAsync(
        store.loadWorkflowLoraDraft,
      ))!.edits;
      expect(draftEdits.single.active, isFalse);

      await tester.tap(_key('workflow-lora-remove-72-0'));
      await tester.pump();
      await flush();
      expect(_key('workflow-lora-72-0'), findsNothing);
      draftEdits = (await tester.runAsync(store.loadWorkflowLoraDraft))!.edits;
      expect(draftEdits.single.removed, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 20));
    },
  );
}
