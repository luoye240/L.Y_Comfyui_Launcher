import 'package:flutter/material.dart';

import '../../../l10n/l10n.dart';
import '../../core/widgets.dart';
import 'studio_view_model.dart';

Future<bool> sendPromptToStudio(
  BuildContext context,
  StudioViewModel vm,
  String text, {
  required String title,
}) async {
  var target = DraftTarget.first;
  var newPage = false;
  if (vm.dualPass) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(tr('放到成稿')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (vm.samePrompts)
                  Text(tr('同词模式将写入一采，二采同步使用'))
                else
                  for (final item in [
                    (DraftTarget.first, tr('一采成稿')),
                    (DraftTarget.second, tr('二采成稿')),
                    (DraftTarget.both, tr('同时写入两次采样')),
                  ])
                    ListTile(
                      key: ValueKey('draft-send-${item.$1.name}'),
                      leading: Icon(
                        target == item.$1
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                      ),
                      title: Text(item.$2),
                      onTap: () => update(() => target = item.$1),
                    ),
                CheckboxListTile(
                  value: newPage,
                  title: Text(tr('新建成稿页')),
                  onChanged: (v) => update(() => newPage = v ?? false),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(tr('放到成稿')),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted || confirmed != true) return false;
  }
  final problem = vm.sendToDraft(
    (time: DateTime.now(), text: text),
    title: title,
    target: target,
    newPage: newPage,
  );
  if (problem != null) {
    showToast(context, problem, warn: true);
    return false;
  }
  return true;
}
