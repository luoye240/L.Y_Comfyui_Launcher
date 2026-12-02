import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_preferences.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import 'package:nai_launcher/presentation/ui/settings/settings_contract.dart';
import 'package:nai_launcher/presentation/ui/settings/settings_intel.dart';
import 'package:nai_launcher/presentation/ui/settings/settings_scope.dart';
import 'package:nai_launcher/presentation/ui/settings/settings_system.dart';

import '../../helpers/comfyui_fixture.dart';
import '../../helpers/comfyui_u2_fixture.dart';

class _LocalHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..idleTimeout = Duration.zero;
}

Finder _key(String id) => find.byKey(ValueKey('workbench-$id'));

void main() {
  testWidgets(
    'draft, compact navigation, and exact drag deltas survive a reopen',
    (tester) async {
      tester.view.physicalSize = const Size(1550, 940);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      HttpOverrides.global = _LocalHttp();
      final fixture = (await tester.runAsync(ComfyUITestFixture.start))!;
      final directory = Directory.systemTemp.createTempSync(
        'workbench-persist-',
      );
      final store = ComfyUIWorkbenchStore(
        directory,
        defaultServerUrl: fixture.url,
      );
      final state = GlobalKey<ComfyUIWorkbenchState>();
      final policy = ComfyUIWorkbenchHttpOverrides();
      var preparingOnline = 0;
      final onlineReady = Completer<void>();
      addTearDown(() async {
        HttpOverrides.global = null;
        await fixture.close();
        try {
          await directory.delete(recursive: true);
        } on FileSystemException catch (error) {
          if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
        }
      });
      u2InstallNodes(fixture);
      final graph = u2FixtureGraph(0);
      final template = u2Bind(graph, 0, fixture);
      await tester.runAsync(() async {
        await store.saveWorkflow(
          ComfyUIWorkbenchWorkflow(template, utf8.encode(jsonEncode(graph))),
        );
        await store.save(
          ComfyUIWorkbenchSettings(
            serverUrl: fixture.url,
            selectedWorkflow: comfyUIWorkflowKey(template),
          ),
        );
      });

      Future<void> until(bool Function() test) async {
        for (var i = 0; !test() && i < 200; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 25));
        }
        expect(test(), isTrue);
      }

      Future<void> open() async {
        await tester.pumpWidget(
          ComfyUIWorkbenchApp(
            store: store,
            workbenchKey: state,
            locale: const Locale('en'),
            httpOverrides: policy,
            prepareOnline: () {
              preparingOnline++;
              return onlineReady.future;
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

      Future<void> stop() async {
        var stopped = false;
        state.currentState!.stopTracking().then((_) => stopped = true);
        await until(() => stopped);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }

      await open();
      expect(tester.getSize(_key('navigation')).width, 48);
      final prompt = _key('positive');
      final initial = tester.getSize(prompt).height;
      final drag = await tester.startGesture(
        tester.getCenter(_key('resize-prompt')),
      );
      for (var i = 0; i < 12; i++) {
        await drag.moveBy(const Offset(0, 7));
      }
      await drag.up();
      await tester.pump();
      expect(tester.getSize(prompt).height, closeTo(initial + 84, 1));
      await tester.enterText(_key('width'), '1024');
      await tester.enterText(_key('height'), '768');
      await tester.enterText(prompt, 'a new local draft');
      await tester.tap(_key('toggle-navigation'));
      await tester.pump();
      expect(tester.getSize(_key('navigation')).width, greaterThan(48));
      await stop();

      await open();
      expect(tester.getSize(_key('navigation')).width, 48);
      TextEditingController number(String id) => tester
          .widget<TextField>(
            find.descendant(of: _key(id), matching: find.byType(TextField)),
          )
          .controller!;
      expect(number('width').text, '1024');
      expect(number('height').text, '768');
      expect(
        tester.widget<TextField>(prompt).controller!.text,
        'a new local draft',
      );
      expect(tester.getSize(prompt).height, closeTo(initial + 84, 1));
      expect(preparingOnline, 0);

      await tester.tap(_key('settings'));
      await tester.pump();
      await tester.tap(_key('settings-agent'));
      await tester.pump();
      final agent = find.byType(SettingsAgentPage);
      expect(agent, findsOneWidget);
      SettingsScope.of(
        tester.element(agent),
      ).actions.onChanged(SettingKey.agentEnterToSend, false);
      await tester.pump();
      await tester.tap(_key('settings-network'));
      await tester.pump();
      final network = find.byType(SettingsNetworkPage);
      expect(network, findsOneWidget);
      final change = SettingsScope.of(
        tester.element(network),
      ).actions.onChanged;
      change(SettingKey.proxyMode, 'manual');
      change(SettingKey.proxyHost, '127.0.0.1');
      change(SettingKey.proxyPort, '7890');
      change(SettingKey.proxyEnabled, true);
      await tester.pump();
      expect(policy.forUri(Uri.parse(fixture.url)), 'DIRECT');
      expect(
        policy.forUri(Uri.parse('https://example.invalid/')),
        'PROXY 127.0.0.1:7890',
      );
      await tester.tap(_key('online-tab'));
      await tester.pump();
      expect(preparingOnline, 1);
      await tester.tap(_key('workspace-tab'));
      await tester.pump();
      await tester.tap(_key('online-tab'));
      await tester.pump();
      expect(preparingOnline, 1);
      expect(tester.takeException(), isNull);
      await stop();
      final saved = (await tester.runAsync(store.loadPreferences))!;
      expect(saved.enterSends, isFalse);
      expect(saved.proxyAddress(null), '127.0.0.1:7890');
      expect(fixture.posts, isEmpty);
    },
  );
}
