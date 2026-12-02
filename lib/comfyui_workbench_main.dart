import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:window_manager/window_manager.dart';

import 'core/network/proxy_service.dart';
import 'core/utils/app_logger.dart';
import 'core/utils/studio_sandbox.dart';
import 'core/utils/app_support_directory.dart';
import 'core/constants/storage_keys.dart';
import 'data/models/settings/proxy_settings.dart';
import 'data/services/comfyui_agent_model_store.dart';
import 'data/services/comfyui_workbench_store.dart';
import 'data/services/comfyui_workbench_preferences.dart';
import 'presentation/screens/comfyui_workbench/comfyui_workbench.dart';
import 'presentation/screens/comfyui_workbench/comfyui_workbench_selftest.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final parent = studioSandboxRoot() ?? p.dirname(Platform.resolvedExecutable);
  final store = ComfyUIWorkbenchStore(
    Directory(p.join(parent, 'comfyui-workbench-data')),
  );
  await AppLogger.initialize(
    logDirectory: p.join(store.directory.path, 'logs'),
  );
  final reuseDirectory = Directory(
    p.join(store.directory.path, 'online-gallery'),
  );
  usePortableApplicationSupport(reuseDirectory);
  final network = ComfyUIWorkbenchHttpOverrides();
  HttpOverrides.global = network;

  final selftestArg = args
      .where((arg) => arg == '--agent-selftest' || arg.startsWith('--agent-selftest='))
      .firstOrNull;
  if (selftestArg != null) {
    final reportPath = selftestArg.startsWith('--agent-selftest=')
        ? selftestArg.substring('--agent-selftest='.length).trim()
        : '';
    final prefs = await store.loadPreferences();
    final sysProxy = prefs.proxy.enabled && prefs.proxy.mode == ProxyMode.auto
        ? await ProxyService.readSystemProxyAddress()
        : null;
    final proxy = prefs.proxyAddress(sysProxy);
    network.address = proxy;
    final modelStore = ComfyUIAgentModelStore(store.directory);
    final modelSettings = await modelStore.load();
    final apiKey = await modelStore.readKey(modelSettings) ?? '';
    final report = apiKey.isEmpty
        ? const ComfyUIWorkbenchSelfTestReport([
            ComfyUIWorkbenchSelfTestCaseResult(
              name: '0. 密钥读取',
              passed: false,
              elapsedMs: 0,
              toolsCalled: [],
              detail: '未检测到已保存的 API Key',
            ),
          ])
        : await runComfyUIWorkbenchSelfTest(
            store: store,
            settings: modelSettings,
            apiKey: apiKey,
            proxyAddress: proxy,
          );
    if (reportPath.isNotEmpty) {
      await File(reportPath).writeAsString(
        const JsonEncoder.withIndent('  ').convert(report.toJson()),
      );
    }
    stdout.writeln(report.formatSummary());
    await AppLogger.flush();
    exit(report.allPassed ? 0 : 1);
  }
  final workbench = GlobalKey<ComfyUIWorkbenchState>();
  await windowManager.ensureInitialized();
  final title = studioWindowTitle('ComfyUI Workbench');
  await windowManager.setPreventClose(true);
  windowManager.addListener(_WorkbenchWindow(workbench));
  unawaited(
    windowManager.waitUntilReadyToShow(
      WindowOptions(
        title: title,
        size: const Size(1440, 950),
        minimumSize: const Size(840, 620),
        center: true,
      ),
      () async {
        await windowManager.setTitle(title);
        await windowManager.show();
        await windowManager.focus();
      },
    ),
  );
  runApp(
    ComfyUIWorkbenchApp(
      store: store,
      workbenchKey: workbench,
      httpOverrides: network,
      prepareOnline: () async {
        sqfliteFfiInit();
        final hive = Directory(p.join(reuseDirectory.path, 'hive'));
        await hive.create(recursive: true);
        Hive.init(hive.path);
        if (!Hive.isBoxOpen(StorageKeys.settingsBox)) {
          await Hive.openBox(StorageKeys.settingsBox);
        }
      },
    ),
  );
}

class _WorkbenchWindow extends WindowListener {
  _WorkbenchWindow(this.workbench);

  final GlobalKey<ComfyUIWorkbenchState> workbench;
  bool _closing = false;

  @override
  Future<void> onWindowClose() async {
    if (_closing) return;
    _closing = true;
    try {
      try {
        await windowManager.hide();
      } finally {
        await workbench.currentState?.stopTracking();
      }
    } finally {
      await windowManager.destroy();
    }
  }
}
