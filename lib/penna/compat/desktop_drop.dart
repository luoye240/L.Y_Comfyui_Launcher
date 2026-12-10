import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';
import 'package:super_drag_and_drop/super_drag_and_drop.dart';

class DropItem {
  const DropItem(this.path);
  final String path;
}

class DropDoneDetails {
  const DropDoneDetails(this.files, {this.globalPosition = Offset.zero});
  final List<DropItem> files;
  final Offset globalPosition;
}

class DropEvent {}

class DropTarget extends StatelessWidget {
  const DropTarget({
    super.key,
    required this.child,
    this.onDragDone,
    this.onDragEntered,
    this.onDragExited,
  });

  final Widget child;
  final void Function(DropDoneDetails details)? onDragDone;
  final void Function(DropEvent details)? onDragEntered;
  final void Function(DropEvent details)? onDragExited;

  @override
  Widget build(BuildContext context) {
    if (!Platform.isWindows || Platform.environment['FLUTTER_TEST'] == 'true') {
      return child;
    }
    return DropRegion(
      formats: const [Formats.fileUri],
      onDropOver: (event) => DropOperation.copy,
      onDropEnter: (_) => onDragEntered?.call(DropEvent()),
      onDropLeave: (_) => onDragExited?.call(DropEvent()),
      onPerformDrop: (event) async {
        final paths = <DropItem>[];
        for (final item in event.session.items) {
          final reader = item.dataReader;
          if (reader == null) continue;
          final c = Completer<void>();
          reader.getValue(
            Formats.fileUri,
            (uri) {
              if (uri != null) {
                try {
                  paths.add(DropItem(uri.toFilePath()));
                } catch (_) {}
              }
              if (!c.isCompleted) c.complete();
            },
            onError: (_) {
              if (!c.isCompleted) c.complete();
            },
          );
          await c.future;
        }
        if (paths.isNotEmpty) {
          onDragDone?.call(
            DropDoneDetails(paths, globalPosition: event.position.global),
          );
        }
      },
      child: child,
    );
  }
}
