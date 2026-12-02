import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/data/services/comfyui_prompt_block.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench_prompt_controller.dart';
import 'package:nai_launcher/presentation/ui/blocks/blocks_contract.dart';
import 'package:nai_launcher/presentation/ui/blocks/blocks_page.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';

import '../../helpers/comfyui_fixture.dart';

class _LocalHttp extends HttpOverrides {}

Finder _key(String name) => find.byKey(ValueKey('workbench-$name'));

void main() {
  testWidgets('blocks replace a selection, insert into each target, and undo', (
    tester,
  ) async {
    HttpOverrides.global = _LocalHttp();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 950);
    final temp = Directory.systemTemp.createTempSync('workbench-blocks-');
    final server = (await tester.runAsync(ComfyUITestFixture.start))!;
    final store = ComfyUIWorkbenchStore(temp, defaultServerUrl: server.url);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() async {
      HttpOverrides.global = null;
      await server.close();
      try {
        await temp.delete(recursive: true);
      } on FileSystemException catch (error) {
        if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
      }
    });

    Future<void> until(bool Function() ready) async {
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (!ready() && DateTime.now().isBefore(deadline)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 25));
      }
      expect(ready(), isTrue);
    }

    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> flush() async {
      var flushed = false;
      store.flush().then((_) => flushed = true);
      await until(() => flushed);
    }

    await tester.pumpWidget(
      ComfyUIWorkbenchApp(store: store, locale: const Locale('en')),
    );
    await until(
      () =>
          find.byTooltip('ComfyUI · Connected · 0.46.2').evaluate().isNotEmpty,
    );

    Future<void> block(
      String target,
      String name,
      String text,
      ComfyUIBlockCategory category,
    ) async {
      await tester.tap(_key('blocks-$target'));
      await until(
        () =>
            _key('block-new').evaluate().isNotEmpty &&
            tester.widget<FilledButton>(_key('block-new')).onPressed != null,
      );
      await tap(_key('block-new'));
      await tester.enterText(_key('block-name'), name);
      await tester.enterText(_key('block-text'), text);
      tester
          .widget<DropdownButton<ComfyUIBlockCategory>>(_key('block-category'))
          .onChanged!(category);
      await tester.pump();
      await tap(_key('block-save'));
      await until(() => find.text(name).evaluate().isNotEmpty);
      await tester.enterText(_key('block-search'), name);
      await tester.pumpAndSettle();
      await tap(find.widgetWithText(ListTile, name));
    }

    await tester.enterText(_key('positive'), 'harbor, replace me, dawn');
    final originalHeight = tester.getSize(_key('positive')).height;
    await tester.drag(_key('resize-prompt'), const Offset(0, 72));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(_key('positive')).height,
      greaterThan(originalHeight),
    );
    final positive =
        tester.widget<TextField>(_key('positive')).controller!
            as WorkbenchPromptController;
    positive.selection = const TextSelection(baseOffset: 8, extentOffset: 18);
    await block(
      'prompt',
      'Finish',
      'fine detail',
      ComfyUIBlockCategory.quality,
    );
    expect(positive.expandedText, 'harbor, fine detail, dawn');
    expect(find.text('Finish'), findsOneWidget);
    expect(find.text('fine detail'), findsNothing);
    await tap(_key('undo-block'));
    expect(positive.text, 'harbor, replace me, dawn');
    expect(
      positive.selection,
      const TextSelection(baseOffset: 8, extentOffset: 18),
    );

    await tap(_key('prompt-tab-negative'));
    await tester.enterText(_key('negative'), 'blur');
    await block(
      'prompt',
      'Lens issue',
      'lens flare',
      ComfyUIBlockCategory.photography,
    );
    expect(
      (tester.widget<TextField>(_key('negative')).controller!
              as WorkbenchPromptController)
          .expandedText,
      'blur, lens flare',
    );

    await tap(_key('prompt-tab-positive'));
    await block(
      'prompt',
      'Light',
      'warm rim light',
      ComfyUIBlockCategory.lighting,
    );
    expect(positive.expandedText, contains('warm rim light'));
    await flush();
    final blocks = (await tester.runAsync(store.loadPromptBlocks))!;
    expect(blocks.map((item) => item.category), ComfyUIBlockCategory.values);

    await tap(_key('prompt-tab-negative'));
    await tester.enterText(_key('negative'), 'blur, dawn');
    final negative =
        tester.widget<TextField>(_key('negative')).controller!
            as WorkbenchPromptController;
    negative.selection = const TextSelection.collapsed(offset: 4);
    await tap(_key('blocks-tab'));
    final library = _key('blocks-page');
    await until(
      () =>
          library.evaluate().isNotEmpty &&
          !tester.widget<BlocksLibraryPage>(library).data.loading,
    );
    final page = tester.widget<BlocksLibraryPage>(library);
    final existing = page.data.blocks.singleWhere(
      (block) => block.title == 'Lens issue',
    );
    var savedBlock = false;
    unawaited(
      page.actions
          .onSave(
            existing.id,
            BlockDraft.of(
              existing,
            ).copyWith(title: 'Refined lens', text: 'sharp glare', plain: true),
          )
          .then((_) => savedBlock = true),
    );
    await until(() => savedBlock);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<BlocksLibraryPage>(library)
          .data
          .blocks
          .singleWhere((block) => block.id == existing.id)
          .content,
      'sharp glare',
    );
    tester.view.physicalSize = const Size(840, 620);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.widget<BlocksLibraryPage>(library).actions.onInsert([existing.id]);
    await until(() => library.evaluate().isEmpty);
    expect(negative.expandedText, 'blur, sharp glare, dawn');
    expect(find.text('Refined lens'), findsOneWidget);
    await tap(_key('undo-block'));
    expect(negative.expandedText, 'blur, dawn');
    await flush();
    final saved = (await tester.runAsync(store.loadPromptBlocks))!;
    expect(
      saved.singleWhere((block) => block.id == existing.id).text,
      'sharp glare',
    );
    expect(server.posts, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await flush();
  });
}
