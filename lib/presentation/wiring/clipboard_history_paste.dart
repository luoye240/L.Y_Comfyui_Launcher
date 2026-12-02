import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Routes native Win+V pastes through the focused editor's existing actions.
class ClipboardHistoryPaste {
  ClipboardHistoryPaste({this.onFallbackPaste});

  static const channel = MethodChannel('com.nailauncher/clipboard_history');

  final VoidCallback? onFallbackPaste;

  void register() => channel.setMethodCallHandler(_handle);

  void dispose() => channel.setMethodCallHandler(null);

  Future<void> _handle(MethodCall call) async {
    if (call.method != 'paste') throw MissingPluginException();
    final context = FocusManager.instance.primaryFocus?.context;
    if (context != null) {
      const intent = PasteTextIntent(SelectionChangedCause.keyboard);
      final action = Actions.maybeFind<PasteTextIntent>(context);
      if (action != null && action.isEnabled(intent)) {
        Actions.maybeInvoke<PasteTextIntent>(context, intent);
        return;
      }
    }
    onFallbackPaste?.call();
  }
}
