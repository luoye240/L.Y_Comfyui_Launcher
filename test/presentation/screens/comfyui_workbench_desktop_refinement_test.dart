import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:nai_launcher/core/comfyui/comfyui_works.dart';
import 'package:nai_launcher/data/services/comfyui_chat_store.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/data/services/metadata/unified_metadata_parser.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import 'package:path/path.dart' as p;

import '../../helpers/comfyui_fixture.dart';
import 'package:nai_launcher/presentation/widgets/gallery/timeline/gallery_timeline_header.dart';

class _LocalHttp extends HttpOverrides {}

class _FolderPicker extends FilePicker {
  _FolderPicker(this.path);

  final String path;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    bool lockParentWindow = false,
  }) async => path;
}

Finder _key(String id) => find.byKey(ValueKey('workbench-$id'));

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (!ready() && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(ready(), isTrue);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'resizes all four panes and saves long instructions and chat history',
    (tester) async {
      tester.view.physicalSize = const Size(1920, 1040);
      tester.view.devicePixelRatio = 1;
      HttpOverrides.global = _LocalHttp();
      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      final root = Directory.systemTemp.createTempSync('workbench-chats-');
      final store = ComfyUIWorkbenchStore(root, defaultServerUrl: server.url);
      final chats = ComfyUIChatStore(root);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() async {
        HttpOverrides.global = null;
        await server.close();
        try {
          await root.delete(recursive: true);
        } on FileSystemException catch (error) {
          if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
        }
      });

      const oldId = '00000000-0000-4000-8000-000000000001';
      final instruction = '${List.filled(8700, '文').join()}尾部';
      await tester.runAsync(() async {
        await chats.save(
          ComfyUIChat(
            id: oldId,
            updatedAt: DateTime(2026, 11, 25),
            input: 'old draft',
            instructions: 'old instruction',
            lines: const [
              (user: true, text: 'First shore question', taskId: null),
              (user: false, text: 'Earlier answer', taskId: null),
            ],
          ),
        );
        await chats.select(oldId);
      });

      final state = GlobalKey<ComfyUIWorkbenchState>();
      Future<void> open() async {
        await tester.pumpWidget(
          ComfyUIWorkbenchApp(
            store: store,
            workbenchKey: state,
            locale: const Locale('en'),
          ),
        );
        await _until(tester, () => _key('toggle-agent').evaluate().isNotEmpty);
        await tester.tap(_key('toggle-agent'));
        await tester.pump();
        await _until(
          tester,
          () =>
              _key('agent-input').evaluate().isNotEmpty &&
              tester.widget<TextField>(_key('agent-input')).enabled == true,
        );
      }

      await open();
      expect(find.text('Earlier answer', findRichText: true), findsOneWidget);
      expect(
        tester.widget<TextField>(_key('agent-input')).controller!.text,
        'old draft',
      );
      Future<void> resize(String id, String panel, double delta) async {
        final before = tester.getSize(_key(panel)).width;
        await tester.drag(_key('resize-$id'), Offset(delta, 0));
        await tester.pump(const Duration(milliseconds: 180));
        expect(tester.getSize(_key(panel)).width, greaterThan(before + 12));
      }

      await resize('editor', 'generation-settings', 72);
      await resize('history', 'history-panel', -44);
      await resize('agent', 'agent-panel', -330);
      await _tap(tester, _key('agent-open-history'));
      await resize('agent-history', 'agent-history', 36);
      await tester.enterText(_key('agent-history-search'), 'shore');
      await tester.pumpAndSettle();
      expect(_key('agent-chat-$oldId'), findsOneWidget);
      await _tap(tester, _key('agent-new'));
      expect(find.text('Earlier answer', findRichText: true), findsNothing);
      expect(
        tester.widget<TextField>(_key('agent-input')).controller!.text,
        '',
      );

      await _tap(tester, _key('agent-tab-instructions'));
      await _tap(tester, _key('agent-edit-session'));
      await tester.enterText(_key('instruction-text'), instruction);
      await _tap(tester, _key('instruction-save'));
      expect(find.text(instruction), findsNothing);
      expect(
        find.descendant(
          of: _key('agent-session-instructions'),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                widget.maxLines == 3 &&
                (widget.data?.endsWith('…') ?? false),
          ),
        ),
        findsOneWidget,
      );
      await _tap(tester, _key('agent-tab-conversation'));
      await tester.enterText(_key('agent-input'), 'Second unsent draft');
      await _tap(tester, _key('agent-chat-$oldId'));
      expect(find.text('Earlier answer', findRichText: true), findsOneWidget);
      expect(
        tester.widget<TextField>(_key('agent-input')).controller!.text,
        'old draft',
      );

      var stopped = false;
      state.currentState!.stopTracking().then((_) => stopped = true);
      await _until(tester, () => stopped);
      final loaded = (await tester.runAsync(chats.load))!;
      expect(loaded.active, oldId);
      expect(
        loaded.chats
            .where((chat) => chat.input == 'Second unsent draft')
            .single
            .instructions,
        instruction,
      );
      final widths = (await tester.runAsync(store.loadPanelWidths))!;
      expect(
        widths.keys,
        containsAll(['editor', 'history', 'agent', 'agentHistory']),
      );
      final editorWidth = tester.getSize(_key('generation-settings')).width;
      await tester.pumpWidget(const SizedBox.shrink());
      await open();
      expect(find.text('Earlier answer', findRichText: true), findsOneWidget);
      expect(tester.getSize(_key('generation-settings')).width, editorWidth);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'selects a folder, shows embedded model metadata, and links its images from statistics',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 950);
      tester.view.devicePixelRatio = 1;
      HttpOverrides.global = _LocalHttp();
      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      final root = Directory.systemTemp.createTempSync('workbench-folders-');
      final images = Directory(p.join(root.path, 'GalleryFixture'));
      final nested = Directory(p.join(images.path, '26_04_27'));
      final store = ComfyUIWorkbenchStore(
        Directory(p.join(root.path, 'workbench')),
        defaultServerUrl: server.url,
      );
      FilePicker.platform = _FolderPicker(images.path);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() async {
        HttpOverrides.global = null;
        await server.close();
        try {
          await root.delete(recursive: true);
        } on FileSystemException catch (error) {
          if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
        }
      });
      final png = image.encodePng(image.Image(width: 96, height: 64));
      final graph = {
        '1': {
          'class_type': 'UNETLoader',
          'inputs': {'unet_name': 'moss_image_sft.safetensors'},
        },
        '2': {
          'class_type': 'CLIPTextEncode',
          'inputs': {'text': 'A coastal study'},
        },
        '3': {
          'class_type': 'CLIPTextEncode',
          'inputs': {'text': 'noise'},
        },
        '4': {
          'class_type': 'KSampler',
          'inputs': {
            'model': ['1', 0],
            'positive': ['2', 0],
            'negative': ['3', 0],
            'seed': 28092,
            'sampler_name': 'euler',
            'scheduler': 'simple',
            'steps': 20,
            'cfg': 1.0,
          },
        },
        '5': {
          'class_type': 'SaveImage',
          'inputs': {
            'images': ['4', 0],
            'filename_prefix': 'moss-fixture',
          },
        },
      };
      await tester.runAsync(() async {
        await nested.create(recursive: true);
        final original = File(p.join(nested.path, 'moss-fixture.png'));
        await original.writeAsBytes(
          UnifiedMetadataParser.embedPngTextFields(png, {
            'prompt': jsonEncode(graph),
          }),
        );
        await original.setLastModified(DateTime(2026, 11, 26, 15, 30));
        final cache = Directory(p.join(nested.path, '.thumbs'));
        await cache.create();
        await File(p.join(cache.path, 'cached.png')).writeAsBytes(png);
        await File(
          p.join(images.path, 'plain.jpg'),
        ).writeAsBytes(image.encodeJpg(image.Image(width: 60, height: 90)));
        await File(
          p.join(images.path, 'ignore.txt'),
        ).writeAsString('not an image');
      });

      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('en')),
      );
      await _until(tester, () => _key('positive').evaluate().isNotEmpty);
      await _tap(tester, _key('gallery-tab'));
      await tester.tap(find.byTooltip('Add image folder').first);
      await tester.pump();
      String count(String id) => tester.widget<Text>(_key(id)).data!;
      await _until(tester, () => count('gallery-match-count') == '2');
      expect(find.text('moss-fixture.png'), findsNothing);
      await _tap(tester, find.text('GalleryFixture'));
      expect(find.text('26_04_27'), findsOneWidget);
      await _tap(tester, find.text('26_04_27'));
      expect(count('gallery-match-count'), '1');
      expect(
        tester
            .widgetList<GalleryTimelineGroupHeader>(
              find.byType(GalleryTimelineGroupHeader),
            )
            .map((header) => header.section.date),
        contains(DateTime(2026, 4, 27)),
      );
      await _tap(tester, _key('gallery-all'));
      await _tap(tester, _key('gallery-family-moss'));
      expect(count('gallery-match-count'), '1');

      final tile = find.byWidgetPredicate(
        (widget) =>
            widget is InkWell &&
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith(
              'workbench-gallery-select-',
            ),
      );
      final id = (tester.widget<InkWell>(tile).key! as ValueKey<String>).value
          .split('workbench-gallery-select-')
          .last;
      final favorite = _key('gallery-favorite-$id');
      expect(favorite.hitTestable(), findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(tile));
      await tester.pumpAndSettle();
      expect(favorite.hitTestable(), findsOneWidget);
      await _tap(tester, favorite);
      await mouse.removePointer();
      await tester.tap(tile);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      final details = _key('gallery-details-$id');
      expect(
        find.descendant(
          of: details,
          matching: find.text('moss_image_sft.safetensors'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: details, matching: find.text('28092')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: details, matching: find.text('96 × 64')),
        findsOneWidget,
      );
      await _tap(
        tester,
        find.descendant(
          of: _key('gallery-details'),
          matching: find.byTooltip('Collections'),
        ),
      );
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'Scene studies',
      );
      await _tap(
        tester,
        find.widgetWithText(FilledButton, 'Save').hitTestable(),
      );
      await _tap(tester, find.text('Scene studies'));
      expect(count('gallery-match-count'), '1');

      await _tap(tester, _key('statistics-tab'));
      await _until(tester, () => count('stats-works') == '2');
      expect(count('stats-favorites'), '1');
      await _tap(tester, _key('stats-model-Moss'));
      expect(count('gallery-match-count'), '1');
      expect(_key('gallery-$id'), findsOneWidget);
      var flushed = false;
      store.flush().then((_) => flushed = true);
      await _until(tester, () => flushed);
      final saved = (await tester.runAsync(store.loadGalleryFolders))!;
      expect(
        saved.roots.map(comfyUIFileKey),
        contains(comfyUIFileKey(images.path)),
      );
      expect(saved.collections['Scene studies'], {id});
      expect(server.posts, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
