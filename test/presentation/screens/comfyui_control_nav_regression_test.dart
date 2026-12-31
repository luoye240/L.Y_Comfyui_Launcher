import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';

import '../../helpers/comfyui_fixture.dart';

class _RealFixtureHttp extends HttpOverrides {}

Finder keyed(String key) => find.byKey(ValueKey(key));

void main() {
  testWidgets(
    'open active session, scroll, leave settings, return without a gray error',
    (tester) async {
      HttpOverrides.global = _RealFixtureHttp();
      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      final dir = Directory.systemTemp.createTempSync(
        'ly-control-nav-fixture-',
      );
      final store = ComfyUIWorkbenchStore(dir, defaultServerUrl: server.url);
      addTearDown(() async {
        HttpOverrides.global = null;
        await server.close();
        try {
          await dir.delete(recursive: true);
        } on FileSystemException catch (e) {
          if (!Platform.isWindows || e.osError?.errorCode != 32) rethrow;
        }
      });
      final port = (await tester.runAsync(() async {
        final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final port = probe.port;
        await probe.close();
        return port;
      }))!;

      tester.view.physicalSize = const Size(1440, 870);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('en')),
      );

      Future<void> wait(Finder f) async {
        for (var i = 0; i < 120 && f.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(f, findsWidgets);
      }

      Future<void> click(Finder finder) async {
        await wait(finder);
        await tester.ensureVisible(finder.first);
        await tester.pump(const Duration(milliseconds: 550));
        await tester.tap(finder.first);
        await tester.pump(const Duration(milliseconds: 550));
      }

      final externalTab = keyed('workbench-settings-external-control');
      final otherTab = keyed('workbench-settings-storage');
      final pane = find.byKey(const PageStorageKey('ly-control-center'));
      final scroll = find.descendant(
        of: pane,
        matching: find.byType(Scrollable),
      );
      final enable = keyed('ly-control-start');
      final disable = keyed('ly-control-stop');
      final portInput = keyed('ly-control-port');
      await click(keyed('workbench-settings'));
      await click(externalTab);
      await tester.scrollUntilVisible(portInput, 260, scrollable: scroll.first);
      await tester.enterText(portInput, '$port');
      await tester.pump(const Duration(milliseconds: 550));
      await click(enable);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump(const Duration(milliseconds: 550));
      for (var i = 0; i < 4; i++) {
        await tester.drag(scroll.first, const Offset(0, 310));
        await tester.pump(const Duration(milliseconds: 550));
      }
      await wait(disable);
      final scope = find.byKey(const PageStorageKey('ly-scope-flows'));
      expect(
        tester.takeException(),
        isNull,
        reason:
            'Opening an isolated session and scrolling should not cause a build exception.',
      );
      await click(scope);
      final search = find.byKey(const ValueKey('ly-flow-search'));
      await tester.enterText(search, 'native');
      await tester.pump(const Duration(milliseconds: 300));
      await click(otherTab);
      expect(pane, findsNothing);
      await click(externalTab);
      expect(
        tester.takeException(),
        isNull,
        reason:
            'An ExpansionTile must not read the list scroll offset as bool.',
      );
      expect(find.byType(ErrorWidget), findsNothing);
      expect(tester.widget<TextFormField>(search).initialValue, 'native');
      tester.view.physicalSize = const Size(1100, 720);
      await tester.pump(const Duration(milliseconds: 500));
      expect(search.hitTestable(), findsOneWidget);
      await click(keyed('ly-tab-2'));
      await click(keyed('ly-control-generate'));
      expect(find.text('Apply permissions now'), findsOneWidget);
      expect(find.textContaining('Live · Enabled'), findsOneWidget);
      await click(keyed('ly-control-generate'));
      expect(find.text('Apply permissions now'), findsNothing);
      for (final tab in [2, 3, 4, 0]) {
        await click(keyed('ly-tab-$tab'));
        expect(disable.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await click(disable);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(seconds: 25));
    },
  );
}
