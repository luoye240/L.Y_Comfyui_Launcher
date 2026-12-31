import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/core/comfyui/comfyui_gallery_thumb_cache.dart';
import 'package:nai_launcher/core/comfyui/comfyui_lora_fingerprint.dart';
import 'package:nai_launcher/core/comfyui/comfyui_works.dart';
import 'package:nai_launcher/data/services/comfyui_lora_combo.dart';
import 'package:nai_launcher/data/services/comfyui_combo_effect.dart';
import 'package:nai_launcher/data/services/comfyui_prompt_block.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';

import '../../helpers/comfyui_fixture.dart';

class _LocalHttp extends HttpOverrides {}

ComfyUIGenerationRecord _workRecord(
  String id, {
  required String positive,
  String negative = '',
  String? outputPath,
  List<ComfyUILora> loras = const [],
  List<String> usedBlockIds = const [],
}) => ComfyUIGenerationRecord(
  taskId: id,
  serverUrl: 'http://127.0.0.1:8188',
  clientId: 'fixture',
  templateId: ComfyUITextToImage.template.id,
  templateVersion: ComfyUITextToImage.template.version,
  source: ComfyUIGenerationSource.manual,
  parameters: ComfyUITextToImageParameters(
    checkpoint: 'model.safetensors',
    positive: positive,
    negative: negative,
    seed: 123,
    loras: loras,
    usedBlockIds: usedBlockIds,
  ),
  capabilities: const ComfyUIGenerationCapabilities(),
  status: ComfyUIGenerationStatus.completed,
  outputPath: outputPath,
  completedAt: DateTime.utc(2026, 12, 13, 12, 0),
);

void main() {
  test(
    'combo effects preserve weight, order, duplicate slots and old recipes',
    () {
      final index = ComfyUILoraFingerprintIndex();
      const a = ComfyUILora(name: 'ink');
      const b = ComfyUILora(name: 'paper');
      const off = ComfyUILora(name: 'off', active: false);
      const combo = ComfyUILoraCombo(
        id: 'id',
        name: 'sample',
        loras: [a, b],
        effects: [
          ComboEffect(
            task: 'test',
            seed: 17,
            recipe: [a, b],
            tags: {2},
            scene: 1,
            star: true,
          ),
        ],
      );
      final restored = combo.patch({'description': 'new'});
      expect(restored.effects.single.star, isTrue);
      expect(restored.effects.single.tags, {2});
      expect(restored.effects.single.scene, 1);
      expect(matchComboRecipe([a, b], [a, off, b], index), ComboMatch.same);
      expect(matchComboRecipe([a, b], [b, a], index), ComboMatch.variant);
      expect(matchComboRecipe([a, a], [a], index), ComboMatch.unrelated);
      expect(
        matchComboRecipe(
          [a],
          [const ComfyUILora(name: 'ink', clipStrength: .8)],
          index,
        ),
        ComboMatch.variant,
      );
      expect(matchComboRecipe([a], [b], index), ComboMatch.unrelated);
      final renamed = ComfyUILora(name: 'old', sha256: 'a' * 64);
      expect(
        matchComboRecipe(
          [renamed],
          [ComfyUILora(name: 'new', sha256: 'a' * 64)],
          index,
        ),
        ComboMatch.same,
      );
      expect(
        matchComboRecipe(
          [renamed],
          [ComfyUILora(name: 'old', sha256: 'b' * 64)],
          index,
        ),
        ComboMatch.unrelated,
      );
      expect(combo.patch({'effects': null}).effects, isEmpty);
    },
  );
  test(
    'ComfyUILoraCombo persists description, previewPath, and lora sha256',
    () {
      const combo = ComfyUILoraCombo(
        id: 'c-1',
        name: '胶片人像',
        description: '适合自然光写实人像，权重 0.6~0.8',
        previewPath: 'D:/covers/film_portrait.png',
        loras: [
          ComfyUILora(
            name: 'style/film_v2.safetensors',
            modelStrength: 0.75,
            clipStrength: 0.75,
            active: true,
            sha256: '0123456789abcdef0123456789abcdef',
          ),
          ComfyUILora(
            name: 'disabled.safetensors',
            modelStrength: 0.5,
            clipStrength: 0.5,
            active: false,
          ),
        ],
      );

      final roundTrip = ComfyUILoraCombo.fromJson(combo.toJson());
      expect(roundTrip.description, '适合自然光写实人像，权重 0.6~0.8');
      expect(roundTrip.previewPath, 'D:/covers/film_portrait.png');
      expect(roundTrip.activeLoras.length, 1);
      expect(
        roundTrip.activeLoras.single.sha256,
        '0123456789abcdef0123456789abcdef',
      );
    },
  );

  test(
    'ComfyUILoraFingerprintIndex relinks renamed and moved LoRAs across combos and history',
    () {
      const hashA =
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      const hashB =
          'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
      final index = ComfyUILoraFingerprintIndex();
      expect(
        index.recordEntries([
          (path: 'old/style_v1.safetensors', sha256: hashA),
          (path: 'detail.safetensors', sha256: hashB),
        ]),
        isTrue,
      );

      // Simulate user renaming & moving style_v1.safetensors on disk.
      expect(
        index.recordEntries([
          (path: 'MOSS/风格/个人命名_柔光.safetensors', sha256: hashA),
        ]),
        isTrue,
      );

      final resolved = index.resolve(
        'old/style_v1.safetensors',
        sha256: hashA,
        availableNames: const [
          'MOSS/风格/个人命名_柔光.safetensors',
          'detail.safetensors',
        ],
      );
      expect(resolved.name, 'MOSS/风格/个人命名_柔光.safetensors');
      expect(resolved.relinked, isTrue);

      // Old historical PNG LoRA name and renamed LoRA resolve to the same canonical key.
      expect(
        index.canonicalKey('old/style_v1.safetensors'),
        index.canonicalKey('MOSS/风格/个人命名_柔光.safetensors'),
      );

      // Serialization round-trip preserves alias resolution.
      final restored = ComfyUILoraFingerprintIndex.fromJson(index.toJson());
      expect(
        restored.canonicalKey('old/style_v1.safetensors'),
        'sha256:$hashA',
      );
    },
  );

  test(
    'ComfyUIWorks matching isolates block polarity and matches LoRA combos by active set regardless of weights',
    () {
      const hashA =
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      const hashB =
          'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
      final fingerprints = ComfyUILoraFingerprintIndex()
        ..recordEntries([
          (path: 'old_film.safetensors', sha256: hashA),
          (path: 'portrait_tone.safetensors', sha256: hashB),
        ])
        ..recordEntries([(path: 'renamed/胶片风格_v2.safetensors', sha256: hashA)]);

      final works = ComfyUIWorks([
        _workRecord(
          'w-id-match',
          positive: '1girl, custom variation of lighting',
          usedBlockIds: const ['blk-pos'],
          loras: const [
            ComfyUILora(name: 'old_film.safetensors', modelStrength: 0.4),
            ComfyUILora(name: 'portrait_tone.safetensors', modelStrength: 0.9),
            ComfyUILora(
              name: 'disabled_lora.safetensors',
              modelStrength: 0.8,
              active: false,
            ),
          ],
        ),
        _workRecord(
          'w-phrase-match',
          positive:
              '1girl, (cinematic soft light:1.2), golden rim light, beach',
          negative: 'plastic skin, bad hands',
          loras: const [
            ComfyUILora(
              name: 'renamed/胶片风格_v2.safetensors',
              modelStrength: 0.85,
            ),
            ComfyUILora(name: 'portrait_tone.safetensors', modelStrength: 0.55),
          ],
        ),
        _workRecord(
          'w-subset-extra',
          positive: '1girl, cinematic soft light, golden rim light',
          negative: 'lowres',
          loras: const [
            ComfyUILora(
              name: 'renamed/胶片风格_v2.safetensors',
              modelStrength: 0.7,
            ),
            ComfyUILora(name: 'portrait_tone.safetensors', modelStrength: 0.6),
            ComfyUILora(name: 'extra_lut.safetensors', modelStrength: 0.3),
          ],
        ),
        _workRecord(
          'w-wrong-polarity',
          positive: 'plastic skin, bad hands',
          negative: 'cinematic soft light, golden rim light',
          loras: const [
            ComfyUILora(name: 'portrait_tone.safetensors', modelStrength: 0.6),
          ],
        ),
      ]);

      // Prompt block: positive matches ID-tracked work & weighted phrase work, NOT negative-only work.
      final posMatches = works
          .matching(
            const ComfyUIWorkFilter(
              promptBlockId: 'blk-pos',
              promptBlockName: '柔光',
              promptBlockText: 'cinematic soft light, golden rim light',
              promptBlockIsNegative: false,
            ),
            const {},
          )
          .map((w) => w.id)
          .toList();
      expect(
        posMatches,
        containsAll(['w-id-match', 'w-phrase-match', 'w-subset-extra']),
      );
      expect(posMatches, isNot(contains('w-wrong-polarity')));

      // Negative block matches ONLY negative text.
      final negMatches = works
          .matching(
            const ComfyUIWorkFilter(
              promptBlockId: 'blk-neg',
              promptBlockName: '避坑',
              promptBlockText: 'plastic skin, bad hands',
              promptBlockIsNegative: true,
            ),
            const {},
          )
          .map((w) => w.id)
          .toList();
      expect(negMatches, ['w-phrase-match']);

      // LoRA combo exact active-set match (weights ignored, disabled ignored, old/new renamed LoRA unified).
      const comboLoras = [
        ComfyUILora(
          name: 'renamed/胶片风格_v2.safetensors',
          modelStrength: 1.0,
          sha256: hashA,
          active: true,
        ),
        ComfyUILora(
          name: 'portrait_tone.safetensors',
          modelStrength: 0.2,
          active: true,
        ),
        ComfyUILora(
          name: 'unused.safetensors',
          modelStrength: 0.5,
          active: false,
        ),
      ];
      final exactLoraMatches = works
          .matching(
            const ComfyUIWorkFilter(
              loraComboName: '胶片双叠',
              loraComboLoras: comboLoras,
              loraComboExactMatch: true,
            ),
            const {},
            loraFingerprints: fingerprints,
          )
          .map((w) => w.id)
          .toList();
      expect(exactLoraMatches, ['w-id-match', 'w-phrase-match']);

      // Subset match includes work that has additional active LoRAs.
      final subsetLoraMatches = works
          .matching(
            const ComfyUIWorkFilter(
              loraComboName: '胶片双叠',
              loraComboLoras: comboLoras,
              loraComboExactMatch: false,
            ),
            const {},
            loraFingerprints: fingerprints,
          )
          .map((w) => w.id)
          .toList();
      expect(subsetLoraMatches, [
        'w-id-match',
        'w-phrase-match',
        'w-subset-extra',
      ]);
    },
  );

  testWidgets(
    'Left prompt blocks page & LoRA combos page jump to filtered gallery and pick preview image',
    (tester) async {
      HttpOverrides.global = _LocalHttp();
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() => HttpOverrides.global = null);

      final dir = Directory.systemTemp.createTempSync('wb-blocks-combos-');
      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      server.png = image.encodePng(image.Image(width: 64, height: 64));
      addTearDown(() async {
        await server.close();
        try {
          await dir.delete(recursive: true);
        } on FileSystemException catch (e) {
          if (!Platform.isWindows || e.osError?.errorCode != 32) rethrow;
        }
      });

      final pngBytes = image.encodePng(image.Image(width: 64, height: 64));
      const task1 = '00000000-0000-4000-8000-000000000001';
      const task2 = '00000000-0000-4000-8000-000000000002';

      final store = ComfyUIWorkbenchStore(dir, defaultServerUrl: server.url);
      final recordStore = ComfyUIGenerationStore(store.taskDirectory);
      final img1Path = recordStore.imageFile(task1).path;
      final img2Path = recordStore.imageFile(task2).path;
      await tester.runAsync(() async {
        await store.savePromptBlocks([
          const ComfyUIPromptBlock(
            id: 'blk-pos-1',
            category: ComfyUIBlockCategory.lighting,
            name: '夕阳柔光',
            text: 'golden sunset, soft rim light',
            polarity: ComfyUIBlockPolarity.positive,
          ),
          const ComfyUIPromptBlock(
            id: 'blk-neg-1',
            category: ComfyUIBlockCategory.quality,
            name: '畸形手部排除',
            text: 'bad hands, extra fingers',
            polarity: ComfyUIBlockPolarity.negative,
          ),
        ]);
        await store.saveLoraCombos([
          const ComfyUILoraCombo(
            id: 'combo-1',
            name: '夕阳人像组合',
            description: '适用于柔和日落与人像特写',
            loras: [
              ComfyUILora(
                name: 'film_v2.safetensors',
                modelStrength: 0.8,
                clipStrength: 0.8,
                active: true,
              ),
            ],
          ),
        ]);
        await recordStore.saveImage(task1, pngBytes);
        await recordStore.write(
          _workRecord(
            task1,
            positive: '1girl, golden sunset, soft rim light',
            negative: 'lowres',
            outputPath: img1Path,
            usedBlockIds: const ['blk-pos-1'],
            loras: const [
              ComfyUILora(name: 'film_v2.safetensors', modelStrength: 0.45),
            ],
          ),
        );
        await recordStore.saveImage(task2, pngBytes);
        await recordStore.write(
          _workRecord(
            task2,
            positive: 'city skyline, neon night',
            negative: 'bad hands, extra fingers',
            outputPath: img2Path,
            usedBlockIds: const ['blk-neg-1'],
            loras: const [
              ComfyUILora(name: 'film_v2.safetensors', modelStrength: 0.5),
              ComfyUILora(name: 'neon_v1.safetensors', modelStrength: 0.6),
            ],
          ),
        );
      });

      Future<void> until(String label, bool Function() condition) async {
        final deadline = DateTime.now().add(const Duration(seconds: 6));
        while (!condition() && DateTime.now().isBefore(deadline)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 25));
        }
        expect(condition(), isTrue, reason: 'Timed out waiting for: $label');
      }

      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('zh')),
      );
      await until(
        'workbench-blocks-tab',
        () => find
            .byKey(const ValueKey('workbench-blocks-tab'))
            .evaluate()
            .isNotEmpty,
      );

      // Save a configuration, change the live prompt, then reload it through the
      // native generation toolbar. This exercises the real UI without submitting.
      await until(
        'generation shell ready',
        () => find
            .byKey(const ValueKey('workbench-generation-shell'))
            .evaluate()
            .isNotEmpty,
      );
      final drawer = find.byKey(
        const ValueKey('workbench-open-generation-tab'),
      );
      if (drawer.hitTestable().evaluate().isNotEmpty) {
        await tester.tap(drawer);
        await tester.pumpAndSettle();
      }
      final recipeButton = find.byKey(
        const ValueKey('workbench-workflow-recipes'),
      );
      final positive = find.byKey(const ValueKey('workbench-positive'));
      final historyTab = find.byKey(
        const ValueKey('workbench-left-tab-generation'),
      );
      if (historyTab.hitTestable().evaluate().isNotEmpty) {
        await tester.tap(historyTab);
        await tester.pumpAndSettle();
      }
      await until(
        'generation recipe and prompt enabled',
        () =>
            recipeButton.evaluate().isNotEmpty &&
            positive.evaluate().isNotEmpty,
      );
      await tester.enterText(positive, 'fixture positive before');
      await tester.tap(recipeButton);
      await until(
        'recipe dialog',
        () => find.byIcon(Icons.save_as_outlined).evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byIcon(Icons.save_as_outlined));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'recipe-fixture',
      );
      await tester.pump();
      await tester.tap(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(FilledButton),
            )
            .last,
      );
      await until(
        'new scoped recipe persisted',
        () => store.recipes.file.existsSync(),
      );
      await tester.pumpAndSettle();
      await tester.enterText(positive, 'keep newly typed text');
      await tester.tap(recipeButton);
      await until(
        'saved recipe listed',
        () => find.text('recipe-fixture').evaluate().isNotEmpty,
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('recipe-fixture'));
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(FilledButton),
            )
            .last,
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(positive).controller!.text,
        'keep newly typed text',
      );

      // 1. Open Left Prompt Blocks Page.
      await tester.tap(find.byKey(const ValueKey('workbench-blocks-tab')));
      await tester.pump(const Duration(milliseconds: 50));
      await until(
        'blocks-card-blk-pos-1',
        () => find
            .byKey(const Key('blocks-card-blk-pos-1'))
            .evaluate()
            .isNotEmpty,
      );

      // All / Positive / Negative chips present and filter cleanly.
      expect(find.byKey(const Key('blocks-quick-all')), findsOneWidget);
      expect(find.byKey(const Key('blocks-quick-positive')), findsOneWidget);
      expect(find.byKey(const Key('blocks-quick-negative')), findsOneWidget);

      await tester.tap(find.byKey(const Key('blocks-quick-negative')));
      await until(
        'blocks-quick-negative hides pos',
        () => find.byKey(const Key('blocks-card-blk-pos-1')).evaluate().isEmpty,
      );
      expect(find.byKey(const Key('blocks-card-blk-neg-1')), findsOneWidget);

      await tester.tap(find.byKey(const Key('blocks-quick-positive')));
      await until(
        'blocks-quick-positive shows pos',
        () => find
            .byKey(const Key('blocks-card-blk-pos-1'))
            .evaluate()
            .isNotEmpty,
      );
      expect(find.byKey(const Key('blocks-card-blk-neg-1')), findsNothing);

      // Single-clicking block card selects it into right Inspector without jumping to gallery.
      final cardPos = find.byKey(const Key('blocks-card-blk-pos-1'));
      await tester.tap(cardPos);
      await until(
        'blocks-insp-match-gallery visible after card tap',
        () => find
            .byKey(const Key('blocks-insp-match-gallery'))
            .evaluate()
            .isNotEmpty,
      );
      expect(find.byKey(const Key('blocks-card-blk-pos-1')), findsOneWidget);
      expect(find.byKey(const Key('blocks-insp-pick-thumb')), findsOneWidget);
      expect(find.byKey(const Key('blocks-insp-ai-summary')), findsOneWidget);

      // Clicking inspector's 「匹配图库」 jumps to filtered Gallery.
      await tester.tap(find.byKey(const Key('blocks-insp-match-gallery')));
      await until(
        'workbench-gallery-preview-pick-banner (block)',
        () => find
            .byKey(const ValueKey('workbench-gallery-preview-pick-banner'))
            .evaluate()
            .isNotEmpty,
      );
      expect(
        find.byKey(const ValueKey('workbench-gallery-$task1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workbench-gallery-$task2')),
        findsNothing,
      );

      // Select task1 details and pick preview image for the block.
      await tester.tap(
        find.byKey(const ValueKey('workbench-gallery-select-$task1')),
      );
      await tester.pump(const Duration(milliseconds: 350));
      await until(
        'workbench-gallery-details-pick-preview-$task1',
        () => find
            .byKey(
              const ValueKey('workbench-gallery-details-pick-preview-$task1'),
            )
            .evaluate()
            .isNotEmpty,
      );
      await tester.ensureVisible(
        find.byKey(
          const ValueKey('workbench-gallery-details-pick-preview-$task1'),
        ),
      );
      await tester.tap(
        find.byKey(
          const ValueKey('workbench-gallery-details-pick-preview-$task1'),
        ),
      );
      await until(
        'savedBlocks previewPath updated',
        () =>
            File('${dir.path}/prompt-blocks.json').existsSync() &&
            File(
              '${dir.path}/prompt-blocks.json',
            ).readAsStringSync().contains(img1Path.replaceAll('\\', '\\\\')),
      );
      await tester.pump(const Duration(milliseconds: 50));
      final savedBlocksJson = File(
        '${dir.path}/prompt-blocks.json',
      ).readAsStringSync();
      final savedBlocks = (jsonDecode(savedBlocksJson)['blocks'] as List)
          .cast<Map<String, dynamic>>()
          .map(ComfyUIPromptBlock.fromJson)
          .toList();
      expect(
        savedBlocks.firstWhere((b) => b.id == 'blk-pos-1').previewPath,
        img1Path,
      );

      // Return back to Prompt Blocks page.
      await tester.tap(
        find.byKey(const ValueKey('workbench-gallery-preview-pick-back')),
      );
      await until(
        'workbench-blocks-page after back',
        () => find
            .byKey(const ValueKey('workbench-blocks-page'))
            .evaluate()
            .isNotEmpty,
      );

      // 2. Open LoRA Combos page.
      await tester.tap(find.byKey(const ValueKey('workbench-lora-combos-tab')));
      await tester.pump(const Duration(milliseconds: 50));
      final switcher = find.byKey(const ValueKey('lora-library-tabs'));
      await tester.tap(
        find.descendant(
          of: switcher,
          matching: find.byKey(const ValueKey('ly-hub-combos')),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await until(
        'lora-combo-card-combo-1',
        () => find
            .byKey(const ValueKey('lora-combo-card-combo-1'))
            .evaluate()
            .isNotEmpty,
      );

      // Verify description text on card, no redundant details button, & separate Inspector buttons.
      expect(
        find.byKey(const ValueKey('lora-combo-details-combo-1')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('lora-combo-card-combo-1')),
          matching: find.text('适用于柔和日落与人像特写'),
        ),
        findsOneWidget,
      );

      // Single-click LoRA combo card selects it into Inspector without jumping to gallery.
      await tester.tap(find.byKey(const ValueKey('lora-combo-card-combo-1')));
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.byKey(const ValueKey('combo-insp-match-gallery')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('combo-insp-pick-preview')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('combo-insp-description')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workbench-gallery-preview-pick-banner')),
        findsNothing,
      );

      await tester.tap(find.byKey(const ValueKey('combo-share')));
      await tester.pumpAndSettle();
      expect(find.text('分享组合 · 夕阳人像组合'), findsOneWidget);
      expect(find.text('name=film_v2.safetensors&sha256=&model=0.8&clip=0.8'), findsOneWidget);
      expect(find.byKey(const ValueKey('combo-share-copy')),findsOneWidget);
      await tester.tap(find.text('关闭').last);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('combo-effects')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('effect-row-$task1')), findsOneWidget);
      expect(find.byKey(const ValueKey('effect-row-$task2')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('effect-star-$task1')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('effects-save')));
      await until(
        'combo effect saved',
        () => File(
          '${dir.path}/lora-combos.json',
        ).readAsStringSync().contains('"effects"'),
      );
      await tester.pumpAndSettle();
      // Click Inspector's 「匹配图库」 -> jumps to filtered Gallery (exact match = task1 only).
      await tester.tap(find.byKey(const ValueKey('combo-insp-match-gallery')));
      await until(
        'workbench-gallery-combo-exact-toggle',
        () => find
            .byKey(const ValueKey('workbench-gallery-combo-exact-toggle'))
            .evaluate()
            .isNotEmpty,
      );
      expect(
        find.byKey(const ValueKey('workbench-gallery-$task1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workbench-gallery-$task2')),
        findsNothing,
      );

      // Switch exact -> subset match toggle -> includes task2 as well!
      await tester.tap(
        find.byKey(const ValueKey('workbench-gallery-combo-exact-toggle')),
      );
      await until(
        'workbench-gallery-$task2 visible on subset toggle',
        () => find
            .byKey(const ValueKey('workbench-gallery-$task2'))
            .evaluate()
            .isNotEmpty,
      );
      expect(
        find.byKey(const ValueKey('workbench-gallery-$task1')),
        findsOneWidget,
      );

      // Pick task2 as combo preview image.
      await tester.tap(
        find.byKey(const ValueKey('workbench-gallery-select-$task2')),
      );
      await tester.pump(const Duration(milliseconds: 350));
      await until(
        'workbench-gallery-details-pick-preview-$task2',
        () => find
            .byKey(
              const ValueKey('workbench-gallery-details-pick-preview-$task2'),
            )
            .evaluate()
            .isNotEmpty,
      );
      final share = find.byKey(const ValueKey('workbench-gallery-share-lora-combo'));
      await tester.ensureVisible(share);
      await tester.pumpAndSettle();
      await tester.tap(share);
      await tester.pumpAndSettle();
      final query = tester.widget<SelectableText>(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(SelectableText),
      )).data!;
      expect(query.split('\n'), hasLength(2));
      expect(query, contains('name=film_v2.safetensors&sha256=&model=0.5'));
      expect(query, contains('name=neon_v1.safetensors&sha256=&model=0.6'));
      await tester.tap(find.text('关闭').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(
          const ValueKey('workbench-gallery-details-pick-preview-$task2'),
        ),
      );
      await tester.tap(
        find.byKey(
          const ValueKey('workbench-gallery-details-pick-preview-$task2'),
        ),
      );
      await until(
        'savedCombos previewPath updated',
        () =>
            File('${dir.path}/lora-combos.json').existsSync() &&
            File(
              '${dir.path}/lora-combos.json',
            ).readAsStringSync().contains(img2Path.replaceAll('\\', '\\\\')),
      );
      await tester.pump(const Duration(milliseconds: 50));
      final savedCombosJson = File(
        '${dir.path}/lora-combos.json',
      ).readAsStringSync();
      final savedCombos = (jsonDecode(savedCombosJson)['combos'] as List)
          .cast<Map<String, dynamic>>()
          .map(ComfyUILoraCombo.fromJson)
          .toList();
      expect(
        savedCombos.firstWhere((c) => c.id == 'combo-1').effects.single.task,
        task1,
      );
      expect(
        savedCombos.firstWhere((c) => c.id == 'combo-1').previewPath,
        img2Path,
      );

      // Navigate away without clicking filter clear (`x`), then re-open Gallery via sidebar:
      // lingering preview-pick banner and route filter must both be cleared.
      await tester.tap(find.byKey(const ValueKey('workbench-workspace-tab')));
      await until(
        'left gallery to workspace',
        () => find
            .byKey(const ValueKey('workbench-gallery-preview-pick-banner'))
            .evaluate()
            .isEmpty,
      );
      await tester.tap(find.byKey(const ValueKey('workbench-gallery-tab')));
      await until(
        're-opened unfiltered gallery shows both tasks',
        () =>
            find
                .byKey(const ValueKey('workbench-gallery-$task1'))
                .evaluate()
                .isNotEmpty &&
            find
                .byKey(const ValueKey('workbench-gallery-$task2'))
                .evaluate()
                .isNotEmpty,
      );
      expect(
        find.byKey(const ValueKey('workbench-gallery-preview-pick-banner')),
        findsNothing,
      );
    },
  );

  test(
    'ComfyUIGalleryThumbCache resolves native/fallback JPEG thumb, skips cancelled items, and hits disk index',
    () async {
      final dir = Directory.systemTemp.createTempSync('thumb_cache_test_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final srcPath = '${dir.path}/sample.png';
      final img = image.Image(width: 480, height: 640);
      image.fill(img, color: image.ColorRgb8(40, 120, 210));
      File(srcPath).writeAsBytesSync(image.encodePng(img));
      final cacheDir = Directory('${dir.path}/thumb-cache');

      final cache = ComfyUIGalleryThumbCache(cacheDir, enabled: true);
      addTearDown(cache.dispose);
      expect(cache.fastCachedPath(srcPath), isNull);

      // Cancelled request returns null without creating a thumbnail file.
      final cancelled = await cache.resolve(
        srcPath,
        maxDimension: 360,
        isStillActive: () => false,
      );
      expect(cancelled, isNull);
      expect(cache.fastCachedPath(srcPath), isNull);

      // Active request generates bounded JPEG and stores fast memory hit.
      final thumbPath = await cache.resolve(
        srcPath,
        maxDimension: 360,
        isStillActive: () => true,
      );
      expect(thumbPath, isNotNull);
      expect(cache.fastCachedPath(srcPath), thumbPath);
      final decoded = image.decodeJpg(File(thumbPath!).readAsBytesSync());
      expect(decoded, isNotNull);
      expect(decoded!.height, 360);
      expect(decoded.width, 270);

      // Fresh instance finds existing thumbnail from async disk index scan.
      final reloaded = ComfyUIGalleryThumbCache(cacheDir, enabled: true);
      addTearDown(reloaded.dispose);
      final rehit = await reloaded.resolve(srcPath, maxDimension: 360);
      expect(rehit, thumbPath);
    },
  );
}
