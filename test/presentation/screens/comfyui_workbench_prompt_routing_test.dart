import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/core/comfyui/comfyui_agent_settings.dart';
import 'package:nai_launcher/penna/ui/features/studio/send_to_draft.dart';
import 'package:nai_launcher/penna/data/services/archive_store.dart';
import 'package:nai_launcher/penna/data/services/config_service.dart';
import 'package:nai_launcher/penna/ui/features/studio/studio_view_model.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/penna/ui/features/layout/layout_page.dart';
import 'package:nai_launcher/penna/ui/features/studio/prompt_pane.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';

import '../../helpers/comfyui_fixture.dart';

class _FixtureHttp extends HttpOverrides {}

void main() {
  late Directory temp;
  late StudioViewModel vm;
  late ConfigService config;
  const layout = '{"layout":"fixture"}';
  final record = (time: DateTime(2026), text: layout);
  setUp(() {
    temp = Directory.systemTemp.createTempSync('ly-prompt-test-');
    config = ConfigService(dir: temp);
    vm = StudioViewModel(
      config: config,
      streamChat: (_) => const Stream.empty(),
    );
    vm.syncDualPassState(enabled: true, samePrompts: false);
  });
  tearDown(() async {
    vm.dispose();
    vm.comfy.dispose();
    config.dispose();
    await temp.delete(recursive: true);
  });

  test(
    'sync sends to visible first pass without replacing hidden second draft',
    () {
      vm.placeDraft('hidden', pass: 2);
      vm.syncDualPassState(enabled: true, samePrompts: true, activePass: 2);
      int? focused;
      vm.onEditingPassChanged = (value) => focused = value;
      expect(
        vm.sendToDraft(record, title: 'layout', target: DraftTarget.second),
        isNull,
      );
      expect(focused, 1);
      expect(vm.pass1FinalPrompt, layout);
      expect(vm.pass2FinalPrompt, 'hidden');
      expect(vm.promptsForGeneration(0), (first: layout, second: layout));
    },
  );

  test(
    'independent second pass import and new page preserve existing drafts',
    () {
      vm.placeDraft('first');
      expect(
        vm.sendToDraft(record, title: 'layout', target: DraftTarget.second),
        isNull,
      );
      expect(vm.editingPass, 2);
      expect(vm.promptsForGeneration(0), (first: 'first', second: layout));
      expect(
        vm.sendToDraft(
          record,
          title: 'layout',
          target: DraftTarget.both,
          newPage: true,
        ),
        isNull,
      );
      expect(vm.promptsForGeneration(1), (first: layout, second: layout));
      expect(vm.promptsForGeneration(0), (first: 'first', second: layout));
    },
  );

  test(
    'existing text needs approval and a pending edit blocks a paired send',
    () {
      vm.placeDraft('old');
      expect(vm.sendToDraft(record, title: 'layout'), isNull);
      expect(vm.pass1FinalPrompt, 'old');
      expect(vm.pending, isNotNull);
      expect(
        vm.sendToDraft(record, title: 'layout', target: DraftTarget.both),
        isNotNull,
      );
      expect(vm.pass2FinalPrompt, isEmpty);
      vm.acceptDiff();
      expect(vm.pass1FinalPrompt, layout);
    },
  );

  test(
    'archived pair survives disk round trip, rename and dedup by second draft',
    () async {
      final file = File('${temp.path}/fixture.json');
      final store = ArchiveStore(file);
      vm.placeDraft('alpha');
      vm.placeDraft('beta', pass: 2);
      vm.syncDualPassState(enabled: true, samePrompts: true, activePass: 2);
      final draft = vm.archiveDraftOf(vm.pages.single)!;
      final pages = [(title: 'one', text: 'alpha', draft: draft)];
      expect(store.saveSeriesDrafts('test', pages), hasLength(1));
      expect(store.saveSeriesDrafts('test', pages), isEmpty);
      store.recategorize(archivePrompt, {'test'}, 'renamed');
      final loaded = ArchiveStore(file);
      await loaded.load();
      vm.syncDualPassState(enabled: false, samePrompts: false);
      expect(vm.restoreArchivedPage(loaded.entries.single), isNull);
      expect(vm.dualPass, isTrue);
      expect(vm.samePrompts, isTrue);
      expect(vm.pass1FinalPrompt, 'alpha');
      expect(vm.pass2FinalPrompt, 'beta');
      vm.setSamePromptsFromPane(false);
      vm.switchEditingPass(2);
      vm.clearDraft();
      vm.placeDraft('gamma', pass: 2);
      expect(
        loaded.saveSeriesDrafts('renamed', [
          (
            title: 'one',
            text: 'alpha',
            draft: vm.archiveDraftOf(vm.pages.last),
          ),
        ]),
        hasLength(1),
      );
      expect(loaded.entries, hasLength(2));
    },
  );

  test('second-only page and legacy entries restore in order', () {
    vm.placeDraft('only-second', pass: 2);
    final page = vm.pages.single;
    final store = ArchiveStore();
    store.add(text: 'legacy');
    store.add(text: vm.archiveTextOf(page), draft: vm.archiveDraftOf(page));
    expect(vm.restoreArchivedSeries('fixture', store.entries), isNull);
    expect(vm.pass1FinalPrompt, isEmpty);
    expect(vm.pass2FinalPrompt, 'only-second');
    vm.openPage(vm.pageIndex + 1);
    expect(vm.pass1FinalPrompt, 'legacy');
  });

  test('failed archive write never reports a successful commit', () {
    File('${temp.path}/blocker').writeAsStringSync('fixture');
    final store = ArchiveStore(File('${temp.path}/blocker/fixture.json'));
    expect(
      store.saveSeriesDrafts('test', [(title: 'a', text: 'abc', draft: null)]),
      isNull,
    );
    expect(store.entries, isEmpty);
    expect(store.add(text: 'abc'), isNull);
  });

  test('invalid agent settings rejected before applying the tool call', () {
    expect(
      parseWorkbenchAgentSettings(
        'size=832x1216 steps=25 cfg=4.5',
        pass: 1,
      )['steps'],
      '25',
    );
    for (final input in [
      'steps=20 denoise=0.3',
      'cfg=NaN',
      'steps=-1',
      'size=3:4',
      'sampler=invalid',
      'dual=maybe',
      'dual=off',
      'seed=123',
      'cfg=4 cfg=6',
    ]) {
      expect(
        () => parseWorkbenchAgentSettings(input, pass: 2, samplers: ['euler']),
        throwsFormatException,
      );
    }
    expect(
      () => parseWorkbenchAgentSettings('steps=20', pass: 1, slots: {'width'}),
      throwsFormatException,
    );
  });

  testWidgets('target dialog sends to second tab, cancel does not edit', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  sendPromptToStudio(context, vm, layout, title: 'layout'),
              child: const Text('send'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('send'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('draft-send-second')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(vm.pass1FinalPrompt, isEmpty);
    expect(vm.pass2FinalPrompt, layout);
    vm.setSamePromptsFromPane(true);
    await tester.tap(find.text('send'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-send-second')), findsNothing);
    await tester.tap(find.byType(TextButton).last);
    await tester.pumpAndSettle();
    expect(vm.pass1FinalPrompt, isEmpty);
    expect(vm.pass2FinalPrompt, layout);
  });

  test(
    'queued page pairs and explicit layout keep their own content',
    () async {
      vm.placeDraft('a1');
      vm.placeDraft('a2', pass: 2);
      vm.addPage();
      vm.placeDraft('b1');
      vm.placeDraft('b2', pass: 2);
      vm.switchEditingPass(2);
      final gate = Completer<void>();
      final events = <(String, String?)>[];
      vm.comfy.executeHook = (prompt, {owner, size, secondPrompt}) async {
        events.add((prompt, secondPrompt));
        await gate.future;
        return (images: <GeneratedImage>[], error: null);
      };
      expect(vm.generatePages([1, 0]), 2);
      final last = vm.comfy.generate(layout);
      vm.clearDraft();
      gate.complete();
      await last;
      expect(events, [('a1', 'a2'), ('b1', 'b2'), (layout, null)]);
      final copied = ComfyJob.fromJson(vm.comfy.jobs[1].toJson());
      expect(copied.secondPrompt, 'b2');
      await vm.comfy.flushed();
    },
  );

  testWidgets(
    'workbench returns from layout to the visible prompt tab in synced mode',
    (tester) async {
      HttpOverrides.global = _FixtureHttp();
      FlutterSecureStorage.setMockInitialValues({});
      addTearDown(() => HttpOverrides.global = null);
      tester.view.physicalSize = const Size(1560, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      addTearDown(server.close);
      final store = ComfyUIWorkbenchStore(temp, defaultServerUrl: server.url);
      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('zh')),
      );
      for (
        var i = 0;
        i < 240 && find.byType(PromptPane).evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump(const Duration(milliseconds: 25));
      }
      final model = tester.widget<PromptPane>(find.byType(PromptPane)).vm;
      Future<void> tapKey(String key) async {
        final item = find.byKey(ValueKey(key));
        await tester.ensureVisible(item);
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      await tapKey('workbench-open-generation-tab');
      await tapKey('workbench-dual-pass-toggle');
      await tapKey('penna-pass-tab-2');
      if (!model.samePrompts) await tapKey('penna-same-prompts-toggle');
      expect(model.editingPass, 2);
      await tapKey('workbench-center-tab-canvas');
      await tapKey('workbench-layout-tab');
      final json = tester
          .widget<LayoutPage>(find.byType(LayoutPage))
          .board
          .json;
      await tester.tap(find.byIcon(Icons.south_west).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton).last);
      await tester.pumpAndSettle();
      expect(find.byType(PromptPane), findsOneWidget);
      expect(model.editingPass, 1);
      expect(model.pass1FinalPrompt, json);
      expect(model.pass2FinalPrompt, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
    },
  );
}
