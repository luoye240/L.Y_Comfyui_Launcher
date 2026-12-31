part of 'comfyui_workbench.dart';

/// Bundled, offline-only page. No access to workbench files or agent APIs.
class _OfflineHtmlTool extends StatefulWidget {
  const _OfflineHtmlTool({required this.mask});
  final bool mask;
  @override
  State<_OfflineHtmlTool> createState() => _OfflineHtmlToolState();
}

class _OfflineHtmlToolState extends State<_OfflineHtmlTool> {
  late final _page = _load();
  lensweb.WebViewEnvironment? _environment;
  bool _exporting = false;

  Future<String> _load() async {
    final html = await rootBundle.loadString(
      widget.mask
          ? 'assets/data/layer_mask.html'
          : 'assets/data/lora_lens.html',
    );
    if (Platform.isWindows) {
      final environment = await lensweb.WebViewEnvironment.create(
        settings: lensweb.WebViewEnvironmentSettings(
          userDataFolder: p.join(
            Directory.systemTemp.path,
            widget.mask ? 'comfyui-mask-$pid' : 'comfyui-lora-lens-$pid',
          ),
          additionalBrowserArguments:
              '--disable-sync --disable-background-networking',
        ),
      );
      if (!mounted) {
        await environment.dispose();
        return '';
      }
      _environment = environment;
    }
    return html;
  }

  Future<bool?> _maskPng(List<dynamic> args) async {
    if (!mounted ||
        _exporting ||
        args.length != 2 ||
        args[1] is! String ||
        !const ['copy', 'save'].contains(args[0])) {
      return false;
    }
    _exporting = true;
    try {
      final data = args[1] as String;
      if (!data.startsWith('iVBORw0KGgo')) return false;
      final bytes = base64Decode(data);
      if (args[0] == 'copy') {
        await writeImageBytesToClipboardAsPng(bytes);
      } else {
        final path = await FilePicker.platform.saveFile(
          fileName: '打码图片.png',
          type: FileType.custom,
          allowedExtensions: const ['png'],
        );
        if (path == null) return null;
        final target = File(
          path.toLowerCase().endsWith('.png') ? path : '$path.png',
        );
        if (target.path != path && await target.exists()) return false;
        await target.writeAsBytes(bytes, flush: true);
      }
      return true;
    } on Object {
      return false;
    } finally {
      _exporting = false;
    }
  }

  Future<bool?> _export(List<dynamic> args) async {
    if (!mounted || _exporting || args.length != 1 || args.first is! String) {
      return null;
    }
    _exporting = true;
    try {
      final text = args.first as String;
      final data = jsonDecode(text);
      if (data is! Map ||
          data['format'] != 'LoRA Lens' ||
          data['loras'] is! List) {
        return false;
      }
      final path = await FilePicker.platform.saveFile(
        fileName: 'LoRA-queries.json',
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (path == null) return null;
      final target = File(
        path.toLowerCase().endsWith('.json') ? path : '$path.json',
      );
      if (target.path != path && await target.exists()) return false;
      await target.writeAsString(text, flush: true);
      return true;
    } on Object {
      return false;
    } finally {
      _exporting = false;
    }
  }

  @override
  void dispose() {
    unawaited(_environment?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: _page,
    builder: (context, snap) {
      if (snap.hasError) {
        return Center(
          child: Text(widget.mask ? "图层打码台加载失败" : context.l10n.lyLensFail),
        );
      }
      if (!snap.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      return lensweb.InAppWebView(
        webViewEnvironment: _environment,
        initialData: lensweb.InAppWebViewInitialData(data: snap.data!),
        initialSettings: lensweb.InAppWebViewSettings(
          useShouldOverrideUrlLoading: true,
          javaScriptCanOpenWindowsAutomatically: false,
          allowFileAccessFromFileURLs: false,
          allowUniversalAccessFromFileURLs: false,
        ),
        shouldOverrideUrlLoading: (_, action) async {
          final url = action.request.url;
          return url?.toString() == 'about:blank' || url?.scheme == 'data'
              ? lensweb.NavigationActionPolicy.ALLOW
              : lensweb.NavigationActionPolicy.CANCEL;
        },
        onWebViewCreated: (controller) {
          controller.addJavaScriptHandler(
            handlerName: widget.mask ? 'maskPng' : 'lensExport',
            callback: widget.mask ? _maskPng : _export,
          );
        },
      );
    },
  );
}
