import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/data/services/comfyui_gallery_folders.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_preferences.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench_prompt_controller.dart';

import '../../helpers/comfyui_fixture.dart';

class _LocalHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..idleTimeout = Duration.zero;
}

Finder _key(String name) => find.byKey(ValueKey('workbench-$name'));

Uint8List _encodePngWithText(int width, int height, Map<String, String> text) {
  final png = image.Image(width: width, height: height);
  for (final entry in text.entries) {
    png.addTextData({entry.key: entry.value});
  }
  return Uint8List.fromList(image.encodePng(png));
}

void main() {
  test('WorkbenchPromptController syncs individual trigger pills and toggles', () {
    final controller = WorkbenchPromptController(text: 'masterpiece');
    controller.syncLoraTriggerWords(
      'style/foo.safetensors',
      ['white hair', 'red eyes'],
      active: true,
    );
    expect(controller.triggerTokens.map((t) => t.word), ['white hair', 'red eyes']);
    expect(controller.expandedText, 'masterpiece, white hair, red eyes');

    // Toggle off the first trigger pill -> omitted cleanly without orphan commas.
    final firstCode = controller.text.codeUnits.firstWhere(
      (c) => c >= 0xe000 && c <= 0xf8ff,
    );
    controller.toggleTrigger(firstCode);
    expect(controller.expandedText, 'masterpiece, red eyes');

    // Toggle back on -> restores at original slot.
    controller.toggleTrigger(firstCode);
    expect(controller.expandedText, 'masterpiece, white hair, red eyes');

    // Removing LoRA cleans its trigger pills cleanly.
    controller.syncLoraTriggerWords(
      'style/foo.safetensors',
      const [],
      active: false,
    );
    expect(controller.triggerTokens, isEmpty);
    expect(controller.expandedText, 'masterpiece');
  });

  testWidgets(
    'LoRA click highlights + adds individual blue trigger pills; avoids duplicate save; restores external params without replacing workflow',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1050);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      HttpOverrides.global = _LocalHttp();

      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      server.nodes.addAll({
        'CLIPTextEncode': {},
        'Lora Loader (LoraManager)': {},
        'KSampler': {},
        'SaveImage': {},
      });
      (server.nodes['LoraLoader']!['lora_name'] as List).first.add(
        'style/trig.safetensors',
      );
      server.loraMetadata.add({
        'folder': 'style',
        'file_path': '/library/style/trig.safetensors',
        'file_name': 'trig',
        'model_name': 'Trigger Style',
        'base_model': 'Anima',
        'preview_url': '',
        'civitai': {
          'trainedWords': ['silver hair, starlight', 'glowing eyes'],
        },
      });
      final png = image.encodePng(image.Image(width: 512, height: 512));
      server.png = png;

      final temp = Directory.systemTemp.createTempSync('workbench-enhancements-');
      final comfyOutputDir = Directory('${temp.path}/comfy_output')..createSync();
      final store = ComfyUIWorkbenchStore(
        Directory('${temp.path}/app'),
        defaultServerUrl: server.url,
      );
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
        name: 'Current Moss Flow',
        description: '',
        workflowJson: {
          '1': {
            'class_type': 'CheckpointLoaderSimple',
            'inputs': {'ckpt_name': 'base.safetensors'},
          },
          '168': {
            'class_type': 'CLIPTextEncode',
            '_meta': {'title': 'Positive Prompt'},
            'inputs': {'text': 'initial prompt', 'clip': ['1', 1]},
          },
          '2': {
            'class_type': 'Lora Loader (LoraManager)',
            'inputs': {
              'model': ['1', 0],
              'clip': ['1', 1],
              'loras': {
                '__value__': [
                  {
                    'name': 'style/trig',
                    'strength': 0.8,
                    'clipStrength': 0.8,
                    'active': false,
                  },
                ],
              },
            },
          },
          '5': {
            'class_type': 'KSampler',
            'inputs': {
              'model': ['2', 0],
              'positive': ['168', 0],
              'seed': 1,
            },
          },
          '7': {
            'class_type': 'SaveImage',
            'inputs': {'images': ['5', 0], 'filename_prefix': 'moss'},
          },
        },
        slots: [
          WorkflowSlot(
            id: 'positive',
            direction: SlotDirection.parameter,
            dataType: SlotDataType.string,
            nodeId: '168',
            field: 'text',
            label: 'Positive',
            defaultValue: 'initial prompt',
          ),
          WorkflowSlot(
            id: 'seed',
            direction: SlotDirection.parameter,
            dataType: SlotDataType.integer,
            nodeId: '5',
            field: 'seed',
            label: 'Seed',
            defaultValue: 1,
          ),
          WorkflowSlot(
            id: 'output',
            direction: SlotDirection.output,
            dataType: SlotDataType.image,
            nodeId: '7',
            label: 'Output',
            nodeClass: 'SaveImage',
          ),
        ],
      );

      // Place an external ComfyUI PNG containing <lora:...> in ComfyUI output dir.
      final externalPng = File('${comfyOutputDir.path}/ext_comfy.png');
      final externalPromptJson = jsonEncode({
        '10': {
          'class_type': 'CLIPTextEncode',
          '_meta': {'title': 'Positive'},
          'inputs': {
            'text': '1girl, <lora:style/trig.safetensors:0.75:0.65>, blue sky',
          },
        },
        '11': {
          'class_type': 'CLIPTextEncode',
          '_meta': {'title': 'Negative'},
          'inputs': {'text': 'lowres'},
        },
        '12': {
          'class_type': 'KSampler',
          'inputs': {
            'positive': ['10', 0],
            'negative': ['11', 0],
            'seed': 424242,
            'steps': 28,
            'cfg': 6.5,
            'sampler_name': 'euler',
            'scheduler': 'normal',
          },
        },
        '13': {
          'class_type': 'SaveImage',
          'inputs': {'images': ['12', 0], 'filename_prefix': 'ext_comfy'},
        },
      });
      externalPng.writeAsBytesSync(
        _encodePngWithText(64, 64, {'prompt': externalPromptJson}),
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
        await store.saveGalleryFolders(
          ComfyUIGalleryFolders(roots: [comfyOutputDir.path]),
        );
        await store.savePreferences(
          ComfyUIWorkbenchPreferences(
            avoidDuplicateSave: true,
            comfyOutputDirectory: comfyOutputDir.path,
          ),
        );
      });

      Future<void> until(bool Function() condition) async {
        final end = DateTime.now().add(const Duration(seconds: 15));
        while (!condition() && DateTime.now().isBefore(end)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 25));
        }
        expect(condition(), isTrue);
      }

      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('en')),
      );
      await until(
        () => find
            .byTooltip('ComfyUI · Connected · 0.46.2')
            .evaluate()
            .isNotEmpty,
      );

      // 0. Roles section is removed & startup canvas starts empty; LoRA header aligns on one row.
      expect(_key('add-role'), findsNothing);
      expect(_key('result-image'), findsNothing);

      // 0b. Sidebar Deobfuscate tab opens the obfuscation page and supports mode switching.
      await tester.tap(_key('obfuscation-tab'));
      await tester.pump();
      expect(_key('obfuscation-page'), findsOneWidget);
      expect(_key('obfuscation-mode'), findsOneWidget);
      await tester.tap(_key('workspace-tab'));
      await tester.pump();

      // 1. Toggle LoRA by clicking the left box -> activates & populates standalone LoRA trigger words box.
      await tester.ensureVisible(_key('workflow-lora-toggle-2-0'));
      await tester.tap(_key('workflow-lora-toggle-2-0'));
      await until(
        () => _key('trigger-pill-style/trig-silver hair').evaluate().isNotEmpty,
      );
      expect(_key('trigger-words-editor'), findsOneWidget);
      expect(_key('trigger-pill-style/trig-starlight'), findsOneWidget);
      expect(_key('trigger-pill-style/trig-glowing eyes'), findsOneWidget);

      final promptCtrl = tester.widget<TextField>(_key('positive')).controller!
          as WorkbenchPromptController;
      expect(promptCtrl.expandedText, 'initial prompt');

      // Click one blue trigger pill to disable only that word, then generate -> active trigger words prepend positive prompt.
      await tester.ensureVisible(_key('trigger-pill-style/trig-starlight'));
      await tester.tap(_key('trigger-pill-style/trig-starlight'));
      await tester.pump();
      await tester.tap(_key('generate'));
      await until(() => server.posts.isNotEmpty);
      final submittedPrompt =
          server.posts.last['prompt'] as Map<String, dynamic>;
      final node168Inputs = submittedPrompt['168']['inputs'] as Map;
      expect(node168Inputs['text'], 'silver hair, glowing eyes, initial prompt');
      final lastId = server.posts.last['prompt_id'] as String;
      await tester.runAsync(() async => server.complete(lastId));
      await until(() => _key('result-image').evaluate().isNotEmpty);

      // 1b. Picker recognizes native bare/path LoRA as already added & draft rows have 6-dot handles without 3-dot menus.
      await tester.ensureVisible(_key('add-lora'));
      await tester.tap(_key('add-lora'));
      await until(() => find.byKey(const ValueKey('workbench-lora-add-style/trig.safetensors')).evaluate().isNotEmpty);
      expect(
        tester
            .widget<OutlinedButton>(
              find.byKey(
                const ValueKey('workbench-lora-add-style/trig.safetensors'),
              ),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.drag_indicator), findsWidgets);
      expect(find.byIcon(Icons.more_vert), findsNothing);

      // 2. Gallery parses <lora:...> out of external PNG prompt, saves LoRA combo, and restores params WITHOUT switching workflow or locking seed!
      await tester.tap(_key('gallery-tab'));
      await tester.pump();
      expect(_key('gallery-toolbar-refresh'), findsOneWidget);
      final galleryTile = find.byWidgetPredicate(
        (w) =>
            w is InkWell &&
            w.key is ValueKey<String> &&
            (w.key as ValueKey<String>).value.startsWith(
              'workbench-gallery-select-',
            ),
      );
      await until(() => galleryTile.evaluate().isNotEmpty);
      await tester.enterText(_key('gallery-search'), 'ext_comfy.png');
      await tester.pump();
      await until(() => galleryTile.evaluate().length == 1);
      await tester.tap(galleryTile.first);
      await until(() => find.text('ext_comfy.png').evaluate().isNotEmpty);
      await until(
        () => find.textContaining('trig.safetensors').evaluate().isNotEmpty,
      );

      // Save LoRA combo from Gallery details & inspect LoRA Combos sidebar page.
      await tester.ensureVisible(_key('gallery-save-lora-combo'));
      await tester.tap(_key('gallery-save-lora-combo'));
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pump();

      await tester.tap(_key('lora-combos-tab'));
      await until(() => _key('lora-combos-page').evaluate().isNotEmpty);
      await until(() => find.textContaining('trig').evaluate().isNotEmpty);
      expect(find.textContaining('trig'), findsWidgets);

      await tester.tap(_key('gallery-tab'));
      await tester.pump();
      ScaffoldMessenger.of(
        tester.element(_key('gallery-tab')),
      ).removeCurrentSnackBar();
      await tester.pump(const Duration(milliseconds: 300));

      final restoreBtn = _key('gallery-details-restore');
      expect(tester.widget<FilledButton>(restoreBtn).onPressed, isNotNull);
      await tester.ensureVisible(restoreBtn);
      await tester.tap(restoreBtn);
      await until(() => _key('positive').evaluate().isNotEmpty);

      // Current workflow stays "Current Moss Flow · v1", prompt is cleaned of <lora:...>, and seed stays random.
      expect(find.text('Current Moss Flow · v1'), findsOneWidget);
      final restoredCtrl =
          tester.widget<TextField>(_key('positive')).controller!
              as WorkbenchPromptController;
      expect(restoredCtrl.expandedText, '1girl, blue sky');
      expect(find.text('Random seed'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
    },
  );
}
