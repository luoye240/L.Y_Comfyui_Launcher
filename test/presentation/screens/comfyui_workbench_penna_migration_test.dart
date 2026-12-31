import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/data/services/comfyui_agent_model_store.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/penna/data/services/config_service.dart';
import 'package:nai_launcher/penna/ui/features/archive/archive_page.dart';
import 'package:nai_launcher/penna/ui/features/notebook/notebook_page.dart';
import 'package:nai_launcher/penna/ui/features/characters/characters_page.dart';
import 'package:nai_launcher/penna/ui/features/layout/layout_page.dart';
import 'package:nai_launcher/penna/ui/features/local/local_page.dart';
import 'package:nai_launcher/penna/ui/features/manga/manga_page.dart';
import 'package:nai_launcher/penna/ui/features/poses/poses_page.dart';
import 'package:nai_launcher/penna/ui/features/settings/settings_local_section.dart';
import 'package:nai_launcher/penna/ui/features/studio/prompt_pane.dart';
import 'package:nai_launcher/penna/ui/features/studio/right_bar.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench_penna_bridge.dart';

import '../../helpers/comfyui_fixture.dart';

class _LocalHttp extends HttpOverrides {}

void main() {
  testWidgets(
    'Penna layout defaults, two-tab left drawer, top-right collapse, center tabs, and RightBar without pencil button',
    (tester) async {
      HttpOverrides.global = _LocalHttp();
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(() => HttpOverrides.global = null);

      final directory = Directory.systemTemp.createTempSync('penna-layout-');
      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      addTearDown(() async {
        await server.close();
        try {
          await directory.delete(recursive: true);
        } on FileSystemException catch (error) {
          if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
        }
      });

      final store = ComfyUIWorkbenchStore(
        directory,
        defaultServerUrl: server.url,
      );
      await tester.runAsync(() async {
        await store.saveAgentInstructions(
          'Always use vivid cinematic chiaroscuro.',
        );
      });

      Future<void> until(bool Function() condition) async {
        final deadline = DateTime.now().add(const Duration(seconds: 12));
        while (!condition() && DateTime.now().isBefore(deadline)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 25));
        }
        expect(condition(), isTrue);
      }

      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('zh')),
      );

      // 1. Wait for Penna PromptPane & Penna Agent to initialize
      await until(() => find.byType(PromptPane).evaluate().isNotEmpty);

      // Left drawer collapsed by default; old nav collapse & agent open buttons gone
      expect(find.byKey(const ValueKey('workbench-left-rail')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('workbench-toggle-parameters')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('workbench-toggle-agent')),
        findsNothing,
      );

      // Far-right Penna Agent open by default, RightBar has NO pencil button (Icons.brush_outlined)
      expect(
        find.byKey(const ValueKey('workbench-penna-agent-row')),
        findsOneWidget,
      );
      expect(find.byType(RightBar), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(RightBar),
          matching: find.byIcon(Icons.brush_outlined),
        ),
        findsNothing,
      );

      // Center defaults to PromptPane and switches cleanly to Canvas
      expect(
        find.byKey(const ValueKey('workbench-center-tab-prompt')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workbench-center-tab-canvas')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('workbench-center-tab-canvas')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('workbench-center-tab-prompt')),
      );
      await tester.pumpAndSettle();

      // 2. Expand left drawer via Generation tab trigger, verify both Gen & History tabs + top-right collapse button
      await tester.tap(
        find.byKey(const ValueKey('workbench-open-generation-tab')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('workbench-left-tab-generation')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workbench-left-tab-history')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workbench-collapse-left-drawer')),
        findsOneWidget,
      );

      // Switch to History inside the unified left drawer
      await tester.tap(
        find.byKey(const ValueKey('workbench-left-tab-history')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('workbench-history-panel')),
        findsOneWidget,
      );

      // Collapse left drawer from top-right button
      await tester.tap(
        find.byKey(const ValueKey('workbench-collapse-left-drawer')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workbench-left-rail')), findsOneWidget);

      // 3. Verify Settings integrates Penna sections alongside Network & Storage
      await tester.tap(find.byKey(const ValueKey('workbench-settings')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('workbench-settings-models')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workbench-settings-agent')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workbench-settings-skills')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workbench-settings-network')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workbench-settings-storage')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workbench-settings-local')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('workbench-settings-web-search')),
      );
      await tester.pumpAndSettle();
      expect(find.text('启用联网搜索'), findsOneWidget);
      expect(find.text('测试联网'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('workbench-settings-local')));
      await tester.pumpAndSettle();
      expect(find.byType(LocalSection), findsOneWidget);

      // 4. Verify the remaining Penna modules and navigation rail.
      expect(
        find.byKey(const ValueKey('workbench-atelier-tab'), skipOffstage: false),
        findsNothing,
      );
      expect(find.text('服饰工坊', skipOffstage: false), findsNothing);
      Future<void> openNavTab(String keyName, Type expectedType) async {
        await tester.tap(find.byKey(ValueKey(keyName)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(expectedType), findsOneWidget);
      }

      await openNavTab('workbench-layout-tab', LayoutPage);
      await openNavTab('workbench-manga-tab', MangaWorkbench);
      await openNavTab('workbench-characters-tab', CharactersPage);
      await openNavTab('workbench-poses-tab', PosesPage);
      await openNavTab('workbench-archive-tab', ArchivePage);
      await openNavTab('workbench-notebook-tab', NotebookPage);
      await openNavTab('workbench-local-tab', LocalPage);

      // Return cleanly to main workspace
      await tester.tap(find.byKey(const ValueKey('workbench-workspace-tab')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(PromptPane), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 6));
    },
  );

  test(
    'migrateLegacySettingsToPenna converts global instructions into first default Piercing prompt',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      final directory = Directory.systemTemp.createTempSync('penna-migrate-');
      addTearDown(() async {
        try {
          await directory.delete(recursive: true);
        } on FileSystemException catch (error) {
          if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
        }
      });

      final store = ComfyUIWorkbenchStore(directory);
      final agentModelStore = ComfyUIAgentModelStore(directory);
      await store.directory.create(recursive: true);
      await store.saveAgentInstructions('Follow anime light discipline.');

      final pennaDir = Directory(
        '${directory.path}${Platform.pathSeparator}penna',
      );
      final config = ConfigService(dir: pennaDir);
      await config.load();

      await PennaWorkbenchBridge.migrateLegacySettingsToPenna(
        pennaDir: pennaDir,
        config: config,
        store: store,
        agentModelStore: agentModelStore,
      );

      expect(config.config.piercing, isTrue);
      expect(config.config.piercingName, '原版全局指令');
      expect(config.config.piercingPrompt, 'Follow anime light discipline.');
      expect(config.config.piercingSaved, isNotEmpty);
      expect(config.config.piercingSaved.first.name, '原版全局指令');
      expect(
        config.config.piercingSaved.first.text,
        'Follow anime light discipline.',
      );
    },
  );
}
