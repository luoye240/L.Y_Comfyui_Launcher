import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/data/services/comfyui_gallery_folders.dart';
import 'package:nai_launcher/data/services/comfyui_lora_combo.dart';
import 'package:nai_launcher/data/services/comfyui_prompt_block.dart';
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
  test(
    'WorkbenchPromptController syncs individual trigger pills and toggles',
    () {
      final controller = WorkbenchPromptController(text: 'masterpiece');
      controller.syncLoraTriggerWords('style/foo.safetensors', [
        'white hair',
        'red eyes',
      ], active: true);
      expect(controller.triggerTokens.map((t) => t.word), [
        'white hair',
        'red eyes',
      ]);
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
    },
  );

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
        'EmptyLatentImage': {},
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

      final temp = Directory.systemTemp.createTempSync(
        'workbench-enhancements-',
      );
      final comfyOutputDir = Directory('${temp.path}/comfy_output')
        ..createSync();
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
            'inputs': {
              'text': 'initial prompt',
              'clip': ['1', 1],
            },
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
          '4': {
            'class_type': 'EmptyLatentImage',
            'inputs': {'width': 1024, 'height': 1024, 'batch_size': 1},
          },
          '5': {
            'class_type': 'KSampler',
            'inputs': {
              'model': ['2', 0],
              'positive': ['168', 0],
              'latent_image': ['4', 0],
              'seed': 1,
            },
          },
          '7': {
            'class_type': 'SaveImage',
            'inputs': {
              'images': ['5', 0],
              'filename_prefix': 'moss',
            },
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
            id: 'width',
            direction: SlotDirection.parameter,
            dataType: SlotDataType.integer,
            nodeId: '4',
            field: 'width',
            label: 'Width',
            defaultValue: 1024,
          ),
          WorkflowSlot(
            id: 'height',
            direction: SlotDirection.parameter,
            dataType: SlotDataType.integer,
            nodeId: '4',
            field: 'height',
            label: 'Height',
            defaultValue: 1024,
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
      Directory('${comfyOutputDir.path}/fixture').createSync();
      File('${comfyOutputDir.path}/fixture/image.png').writeAsBytesSync(png);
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
          'inputs': {
            'images': ['12', 0],
            'filename_prefix': 'ext_comfy',
          },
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
        // A saved draft may carry words from an inactive or removed loader.
        await store.saveGenerationDraft({
          'selection': comfyUIWorkflowKey(template),
          'parameters': {
            'positive': 'initial prompt, starlight',
            'negative': '',
            'width': 1024,
            'height': 1024,
            'seed': 1,
            'steps': 20,
            'cfg': 7.0,
            'sampler': 'euler',
            'scheduler': 'normal',
            'loras': [],
          },
          'trigger_tokens': [
            {'lora_key': 'style/trig', 'word': 'old inactive word'},
            {'lora_key': 'deleted', 'word': 'orphan word'},
          ],
        });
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
      expect(find.byKey(const ValueKey('tools-mask')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tools-prism')));
      await tester.pump();
      expect(_key('obfuscation-page'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('tools-obfuscation')));
      await tester.pump();
      expect(_key('obfuscation-page'), findsOneWidget);
      expect(_key('obfuscation-mode'), findsOneWidget);
      await tester.tap(_key('workspace-tab'));
      await tester.pump();

      await tester.tap(_key('open-generation-tab'));
      await tester.pumpAndSettle();
      // The editor can be narrowed to 264 px. Keep numbers and preset selector reachable.
      await tester.drag(_key('resize-editor'), const Offset(-480, 0));
      await tester.pumpAndSettle();
      await tester.ensureVisible(_key('size-presets'));
      await tester.tap(_key('size-presets'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: _key('size-presets'),
          matching: find.byIcon(Icons.aspect_ratio),
        ),
        findsOneWidget,
      );
      final pad = find.byKey(const Key('layout-size-pad'));
      final rect = tester.getRect(pad);
      await tester.tapAt(
        rect.topLeft +
            Offset(rect.width * 832 / 2048, rect.height * (1 - 1216 / 2048)),
      );
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      for (final dim in ['width', 'height']) {
        final box = find.descendant(
          of: _key(dim),
          matching: find.byType(TextField),
        );
        expect(
          tester.widget<TextField>(box).controller!.text,
          dim == 'width' ? '832' : '1216',
        );
      }
      expect(
        tester.getTopLeft(_key('width')).dy,
        greaterThan(tester.getTopLeft(_key('size-presets')).dy),
      );
      await tester.drag(_key('resize-editor'), const Offset(150, 0));
      await tester.pumpAndSettle();
      expect(_key('trigger-pill-style/trig-old inactive word'), findsNothing);
      expect(_key('trigger-pill-deleted-orphan word'), findsNothing);
      await tester.ensureVisible(_key('trigger-words-refresh'));
      await tester.tap(_key('trigger-words-refresh'));
      await tester.pump();
      expect(_key('trigger-pill-style/trig-old inactive word'), findsNothing);
      expect(_key('trigger-pill-deleted-orphan word'), findsNothing);
      // Turning off the last loader must also clear live trigger words.
      final loader = _key('workflow-lora-toggle-2-0');
      await tester.ensureVisible(loader);
      await tester.tap(loader);
      await until(
        () => _key('trigger-pill-style/trig-silver hair').evaluate().isNotEmpty,
      );
      await tester.ensureVisible(loader);
      await tester.tap(loader);
      await tester.pumpAndSettle();
      expect(_key('trigger-pill-style/trig-silver hair'), findsNothing);
      expect(_key('trigger-pill-style/trig-starlight'), findsNothing);
      expect(_key('trigger-pill-style/trig-glowing eyes'), findsNothing);
      await tester.tap(_key('generate'));
      await until(() => server.posts.isNotEmpty);
      final clean = server.posts.last;
      expect(
        clean['prompt']['168']['inputs']['text'],
        'initial prompt, starlight',
      );
      await tester.runAsync(
        () async => server.complete(clean['prompt_id'] as String),
      );
      await tester.tap(_key('center-tab-canvas'));
      await until(() => _key('result-image').evaluate().isNotEmpty);
      await tester.tap(_key('center-tab-prompt'));
      await tester.pumpAndSettle();

      // 1. Toggle LoRA by clicking the left box -> activates & populates standalone LoRA trigger words box.
      await tester.ensureVisible(_key('workflow-lora-toggle-2-0'));
      await tester.tap(_key('workflow-lora-toggle-2-0'));
      await until(
        () => _key('trigger-pill-style/trig-silver hair').evaluate().isNotEmpty,
      );
      expect(_key('trigger-words-editor'), findsOneWidget);
      expect(_key('trigger-pill-style/trig-starlight'), findsOneWidget);
      expect(_key('trigger-pill-style/trig-glowing eyes'), findsOneWidget);

      final promptCtrl =
          tester.widget<TextField>(_key('positive')).controller!
              as WorkbenchPromptController;
      expect(promptCtrl.expandedText, 'initial prompt, starlight');

      // Click one blue trigger pill to disable only that word, then generate -> active trigger words prepend positive prompt.
      await tester.ensureVisible(_key('trigger-pill-style/trig-starlight'));
      await tester.tap(_key('trigger-pill-style/trig-starlight'));
      await tester.pump();
      await tester.ensureVisible(_key('trigger-words-refresh'));
      await tester.tap(_key('trigger-words-refresh'));
      await tester.pumpAndSettle();
      expect(find.text('2/3'), findsOneWidget);
      promptCtrl.addFrozenBlock(
        const ComfyUIPromptBlock(
          id: 'head',
          name: 'Style',
          text: 'watercolor',
          category: ComfyUIBlockCategory.quality,
        ),
      );
      promptCtrl.addFrozenBlock(
        const ComfyUIPromptBlock(
          id: 'tail',
          name: 'Light',
          text: 'soft light',
          category: ComfyUIBlockCategory.lighting,
        ),
        trailing: true,
      );
      await tester.pumpAndSettle();
      await tester.tap(_key('generate'));
      await until(() => server.posts.length == 2);
      final submittedPrompt =
          server.posts.last['prompt'] as Map<String, dynamic>;
      final node168Inputs = submittedPrompt['168']['inputs'] as Map;
      expect(
        node168Inputs['text'],
        'silver hair, glowing eyes, watercolor, initial prompt, starlight, soft light',
      );
      final lastId = server.posts.last['prompt_id'] as String;
      await tester.runAsync(() async => server.complete(lastId));
      await tester.tap(_key('center-tab-canvas'));
      await until(() => _key('result-image').evaluate().isNotEmpty);
      await tester.tap(_key('center-tab-prompt'));
      await tester.pumpAndSettle();

      // 1b. Picker recognizes native bare/path LoRA as already added & draft rows have 6-dot handles without 3-dot menus.
      await tester.runAsync(
        () => store.saveLoraComboOrganization({
          'folders': [
            {'id': 'inks', 'name': '水墨组合'},
          ],
        }),
      );
      var prepared = false;
      store
          .saveLoraCombos([
            const ComfyUILoraCombo(
              id: 'combo-test',
              folder: 'inks',
              name: 'Warm ink',
              loras: [
                ComfyUILora(name: 'style/trig.safetensors'),
                ComfyUILora(
                  name: 'Ink.safetensors',
                  modelStrength: .6,
                  clipStrength: .4,
                ),
              ],
            ),
            ComfyUILoraCombo(
              id: 'combo-cover',
              name: 'Soft pencil',
              previewPath: externalPng.path,
              loras: const [
                ComfyUILora(name: 'pencil.safetensors'),
                ComfyUILora(name: 'Ink.safetensors'),
              ],
            ),
          ])
          .then((_) => prepared = true);
      await until(() => prepared);
      await tester.ensureVisible(_key('add-lora'));
      await tester.tap(_key('add-lora'));
      await until(
        () => find
            .byKey(const ValueKey('workbench-lora-add-style/trig.safetensors'))
            .evaluate()
            .isNotEmpty,
      );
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
      Finder by(String key) => find.byKey(ValueKey(key));
      await tester.tap(by('picker-combos'));
      await until(() => by('picker-combo-combo-test').evaluate().isNotEmpty);
      final pickerCard = by('picker-combo-combo-test');
      expect(by('picker-combo-grid'), findsOneWidget);
      Future<void> filterCombos(String name) async {
        await tester.tap(by('combo-folder-filter'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(name).last);
        await tester.pumpAndSettle();
      }

      await filterCombos('水墨组合');
      expect(pickerCard, findsOneWidget);
      expect(by('picker-combo-combo-cover'), findsNothing);
      await filterCombos('未分类');
      expect(pickerCard, findsNothing);
      expect(by('picker-combo-combo-cover'), findsOneWidget);
      await filterCombos('全部文件夹');
      expect(
        find.descendant(of: pickerCard, matching: find.text('Warm ink')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: pickerCard,
          matching: find.textContaining('Ink.safetensors'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: pickerCard,
          matching: find.byIcon(Icons.layers_outlined),
        ),
        findsOneWidget,
      );
      expect(tester.getSize(pickerCard).width, lessThanOrEqualTo(196));
      final covered = by('picker-combo-combo-cover');
      expect(
        find.descendant(of: covered, matching: find.byType(Image)),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(covered).dx,
        greaterThan(tester.getTopLeft(pickerCard).dx),
      );
      expect(tester.getTopLeft(covered).dy, tester.getTopLeft(pickerCard).dy);
      await tester.tap(covered);
      await tester.tap(pickerCard);
      await tester.pump();
      expect(find.text('Add  2 LoRA'), findsOneWidget);
      await tester.tap(covered);
      await tester.tap(pickerCard);
      await tester.pump();
      await tester.tap(pickerCard);
      await tester.pump();
      expect(find.text('Add  1 LoRA'), findsOneWidget);
      await tester.tap(by('picker-apply-combos'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Warm ink'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 450));
      var written = false;
      store.flush().then((_) => written = true);
      await until(() => written);
      final saved = (await tester.runAsync(store.loadGenerationDraft))!;
      final savedMember = (saved['parameters']['loras'] as List).single;
      expect(savedMember['preset_group']['name'], 'Warm ink');
      expect(savedMember['model_strength'], .6);
      expect(savedMember['clip_strength'], .4);
      for (final action in ['toggle', 'toggle', 'split']) {
        final handle = by('combo-$action-0');
        await tester.ensureVisible(handle);
        await tester.tap(handle);
        await tester.pumpAndSettle();
      }
      expect(find.text('Warm ink'), findsNothing);
      await tester.ensureVisible(_key('draft-lora-remove-0'));
      await tester.tap(_key('draft-lora-remove-0'));
      await tester.pumpAndSettle();
      var cleared = false;
      store.saveLoraCombos([]).then((_) => cleared = true);
      await until(() => cleared);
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
      await until(() => find.text('Saved LoRA combo').evaluate().isNotEmpty);
      final combos = <ComfyUILoraCombo>[];
      store.loadLoraCombos().then(combos.addAll);
      await until(() => combos.isNotEmpty);
      expect(combos.single.loras.single.name, contains('trig'));

      await tester.tap(_key('lora-combos-tab'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ly-hub-combos')));
      await until(() => _key('lora-combos-page').evaluate().isNotEmpty);
      final card = find.byKey(ValueKey('lora-combo-card-${combos.single.id}'));
      await until(() => card.evaluate().isNotEmpty);
      await tester.tap(card);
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
      expect(restoredCtrl.text, '1girl, blue sky');
      expect(
        restoredCtrl.expandedText,
        'watercolor, 1girl, blue sky, soft light',
      );
      expect(find.text('Random seed'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
    },
  );
}
