import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_launcher/core/comfyui/comfyui.dart';
import 'package:nai_launcher/core/storage/secure_storage_service.dart';
import 'package:nai_launcher/data/services/comfyui_agent_model_store.dart';
import 'package:nai_launcher/data/services/comfyui_chat_store.dart';
import 'package:nai_launcher/data/services/comfyui_workbench_store.dart';
import 'package:nai_launcher/l10n/app_localizations.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_agent_model_settings_page.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import 'package:nai_launcher/presentation/screens/comfyui_workbench/comfyui_workbench_agent.dart';
import 'package:nai_launcher/presentation/wiring/clipboard_history_paste.dart';

import '../../helpers/comfyui_fixture.dart';

class _LocalHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..idleTimeout = Duration.zero;
}

class _MemorySecureStorage extends SecureStorageService {
  final values = <String, String>{};

  @override
  Future<String?> getPromptAssistantApiKey(String configId) async =>
      values[configId];

  @override
  Future<void> savePromptAssistantApiKey(String configId, String key) async {
    values[configId] = key;
  }
}

Finder _key(String name) => find.byKey(ValueKey('workbench-$name'));

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 12));
  while (!ready() && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(ready(), isTrue);
}

void main() {
  testWidgets(
    'sidebar shows 4 groups without shortcut keys; gallery hibernates while keeping filters; LoRA picker persists state, sorts latest, refreshes, and resizes',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      HttpOverrides.global = _LocalHttp();
      final server = (await tester.runAsync(ComfyUITestFixture.start))!;
      server.loraMetadata.addAll([
        {
          'folder': 'styles',
          'file_path': '/library/styles/older.safetensors',
          'file_name': 'older',
          'model_name': 'Alpha Older',
          'base_model': 'Anima',
          'modified': 1700000100,
        },
        {
          'folder': 'styles',
          'file_path': '/library/styles/newer.safetensors',
          'file_name': 'newer',
          'model_name': 'Beta Newer',
          'base_model': 'Anima',
          'modified': 1750000900,
        },
      ]);
      final lorasField =
          server.nodes['LoraLoader']!['lora_name']! as List<List<String>>;
      final lorasList = lorasField.first;
      lorasList
        ..clear()
        ..addAll(['styles/older.safetensors', 'styles/newer.safetensors']);

      final temp = Directory.systemTemp.createTempSync('workbench-r2-');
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

      await tester.pumpWidget(
        ComfyUIWorkbenchApp(store: store, locale: const Locale('en')),
      );
      await _until(
        tester,
        () =>
            _key('generate').evaluate().isNotEmpty &&
            tester.widget<FilledButton>(_key('generate')).onPressed != null,
      );

      // Expand sidebar and check 4 groups without Ctrl key hints.
      await tester.tap(_key('toggle-navigation'));
      await tester.pump();
      expect(find.text('Create'), findsOneWidget);
      expect(find.text('Gallery'), findsOneWidget);
      expect(find.text('Assets'), findsOneWidget);
      expect(find.text('Tools'), findsOneWidget);
      expect(find.text('Ctrl'), findsNothing);

      // Gallery hibernate + filter memory.
      await tester.tap(_key('gallery-tab'));
      await tester.pump();
      expect(_key('local-gallery'), findsOneWidget);
      await tester.enterText(
        find.descendant(
          of: _key('local-gallery'),
          matching: find.byType(TextField),
        ).first,
        'harbor dusk',
      );
      await tester.pump();

      await tester.tap(_key('workspace-tab'));
      await tester.pump();
      // Gallery tree unmounted in background hibernation.
      expect(_key('local-gallery'), findsNothing);

      // Reopen gallery -> search query restored automatically.
      await tester.tap(_key('gallery-tab'));
      await tester.pump();
      expect(_key('local-gallery'), findsOneWidget);
      expect(find.text('harbor dusk'), findsOneWidget);

      await tester.tap(_key('workspace-tab'));
      await tester.pump();

      // LoRA picker: folder memory, latest sort, resize edge, refresh.
      await _until(tester, () => _key('add-lora').evaluate().isNotEmpty);
      await tester.ensureVisible(_key('add-lora'));
      await tester.pump();
      await tester.tap(_key('add-lora'));
      await tester.pump();
      await _until(
        tester,
        () => _key('lora-picker').evaluate().isNotEmpty,
      );
      await _until(
        tester,
        () => find.text('Beta Newer').evaluate().isNotEmpty,
      );

      await tester.tap(find.byKey(const ValueKey('workbench-lora-folder-styles')));
      await tester.pump();
      await tester.tap(find.text('Latest'));
      await tester.pump();

      // Resize picker right edge outward.
      final pickerRectBefore = tester.getRect(_key('lora-picker-panel'));
      await tester.dragFrom(
        Offset(pickerRectBefore.right - 2, pickerRectBefore.center.dy),
        const Offset(30, 0),
      );
      await tester.pump();
      final pickerRectAfter = tester.getRect(_key('lora-picker-panel'));
      expect(pickerRectAfter.width, greaterThan(pickerRectBefore.width + 20));

      // Add a new LoRA on server and tap Refresh button inside picker.
      lorasList.add('styles/fresh.safetensors');
      server.loraMetadata.add({
        'folder': 'styles',
        'file_path': '/library/styles/fresh.safetensors',
        'file_name': 'fresh',
        'model_name': 'Gamma Fresh',
        'base_model': 'Anima',
        'modified': 1790000999,
      });
      await tester.tap(_key('lora-refresh'));
      await tester.pump();
      await _until(
        tester,
        () => find.text('Gamma Fresh').evaluate().isNotEmpty,
      );

      // Latest sorting places Gamma Fresh before Alpha Older in grid order.
      expect(
        tester.getTopLeft(find.text('Gamma Fresh')).dx,
        lessThan(tester.getTopLeft(find.text('Alpha Older')).dx),
      );

      // Close and reopen LoRA picker -> retains folder, sort mode, and resized width.
      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.ensureVisible(_key('add-lora'));
      await tester.pump();
      await tester.tap(_key('add-lora'));
      await tester.pump(const Duration(milliseconds: 250));
      await _until(
        tester,
        () => find.text('Gamma Fresh').evaluate().isNotEmpty,
      );
      expect(
        tester.getRect(_key('lora-picker-panel')).width,
        equals(pickerRectAfter.width),
      );
      expect(
        tester.getTopLeft(find.text('Gamma Fresh')).dx,
        lessThan(tester.getTopLeft(find.text('Alpha Older')).dx),
      );

      await tester.tap(find.byIcon(Icons.close).first);
      await tester.pump();

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 20));
    },
  );

  testWidgets(
    'agent supports multiple toggleable instructions and model settings fetches selectable models',
    (tester) async {
      HttpOverrides.global = _LocalHttp();
      final http = (await tester.runAsync(
        () => HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      ))!;
      http.listen((request) async {
        if (request.uri.path == '/v1/models') {
          request.response
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'data': [
                  {'id': 'model-alpha'},
                  {'id': 'model-beta'},
                ],
              }),
            );
          await request.response.close();
          return;
        }
        request.response.statusCode = 404;
        await request.response.close();
      });

      final temp = Directory.systemTemp.createTempSync('workbench-agent-r2-');
      final storage = _MemorySecureStorage();
      final modelStore = ComfyUIAgentModelStore(temp, secureStorage: storage);
      addTearDown(() async {
        HttpOverrides.global = null;
        await http.close();
        try {
          await temp.delete(recursive: true);
        } on FileSystemException catch (error) {
          if (!Platform.isWindows || error.osError?.errorCode != 32) rethrow;
        }
      });

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ComfyUIAgentModelSettingsPage(
              store: modelStore,
              onSaved: () {},
            ),
          ),
        ),
      );
      await _until(
        tester,
        () => _key('agent-api-url').evaluate().isNotEmpty,
      );

      await tester.enterText(
        _key('agent-api-url'),
        'http://127.0.0.1:${http.port}/v1',
      );
      await tester.enterText(_key('agent-model-id'), '');
      await tester.enterText(_key('agent-api-key'), 'test-secret');
      await tester.tap(_key('agent-fetch-models'));
      await _until(
        tester,
        () => _key('agent-available-models').evaluate().isNotEmpty,
      );

      expect(
        find.descendant(
          of: _key('agent-available-models'),
          matching: find.text('model-alpha'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _key('agent-available-models'),
          matching: find.text('model-beta'),
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(
          of: _key('agent-available-models'),
          matching: find.text('model-beta'),
        ),
      );
      await tester.pump();
      expect(
        tester.widget<TextField>(_key('agent-model-id')).controller!.text,
        'model-beta',
      );

      // Multi-instruction list in Agent Instructions tab.
      var savedGlobal = '';
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: SizedBox(
                width: 420,
                height: 760,
                child: ComfyUIWorkbenchAgent(
                  models: modelStore,
                  sessionFactory: (_, _, _, _) => throw UnimplementedError(),
                  configuration: null,
                  busy: false,
                  task: null,
                  progress: null,
                  confirm: (_, _, _) => null,
                  openResult: (_) {},
                  locateResult: (_) {},
                  globalInstructions: savedGlobal,
                  saveInstructions: (next) async =>
                      setState(() => savedGlobal = next),
                  chats: ComfyUIChatStore(temp),
                  tasks: ComfyUIGenerationStore(temp),
                  historyWidth: 240,
                  resizeHistory: (_, _, _) {},
                  saveWidths: () {},
                  onClosePanel: () {},
                  onOpenModels: () {},
                  closeFocus: FocusNode(),
                ),
              ),
            ),
          ),
        ),
      );
      await _until(
        tester,
        () => _key('agent-tab-instructions').evaluate().isNotEmpty,
      );
      await tester.tap(_key('agent-tab-instructions'));
      await tester.pump();

      await tester.tap(_key('agent-add-global'));
      await tester.pump();
      await tester.enterText(_key('instruction-title'), 'Lighting');
      await tester.enterText(_key('instruction-text'), 'Warm rim light');
      await tester.tap(_key('instruction-save'));
      await tester.pump();

      await tester.tap(_key('agent-add-global'));
      await tester.pump();
      await tester.enterText(_key('instruction-text'), 'Crisp linework');
      await tester.tap(_key('instruction-save'));
      await tester.pump();

      expect(find.text('Lighting'), findsOneWidget);
      expect(find.text('Warm rim light'), findsOneWidget);
      expect(find.text('Crisp linework'), findsOneWidget);

      // Toggle off first instruction checkbox cleanly.
      final firstCheckbox = find.descendant(
        of: _key('agent-global-item-0'),
        matching: find.byType(Checkbox),
      );
      await tester.tap(firstCheckbox);
      await tester.pump();
      expect(savedGlobal, contains('"enabled":false'));
    },
  );

  testWidgets(
    'ClipboardHistoryPaste routes Win+V to TextField when focused and fallback when unfocused',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const clipText = 'win-v-snippet';
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.getData') {
          return {'text': clipText};
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      var fallbackCount = 0;
      final pasteHandler = ClipboardHistoryPaste(
        onFallbackPaste: () => fallbackCount++,
      )..register();
      addTearDown(pasteHandler.dispose);

      final controller = TextEditingController();
      addTearDown(controller.dispose);
      final focus = FocusNode();
      addTearDown(focus.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TextField(controller: controller, focusNode: focus),
          ),
        ),
      );

      // Unfocused -> invokes fallback.
      await tester.runAsync(() async {
        await const StandardMethodCodec().decodeEnvelope(
          (await messenger.handlePlatformMessage(
            ClipboardHistoryPaste.channel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('paste'),
            ),
            (_) {},
          ))!,
        );
      });
      expect(fallbackCount, 1);

      // Focused -> invokes PasteTextIntent into EditableText.
      focus.requestFocus();
      await tester.pump();
      await tester.runAsync(() async {
        await messenger.handlePlatformMessage(
          ClipboardHistoryPaste.channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('paste'),
          ),
          (_) {},
        );
      });
      await tester.pump();
      expect(controller.text, 'win-v-snippet');
      expect(fallbackCount, 1);
    },
  );
}
