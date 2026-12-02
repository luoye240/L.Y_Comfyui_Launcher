import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class WorkbenchResizeSeam extends StatefulWidget {
  const WorkbenchResizeSeam({
    super.key,
    required this.label,
    required this.onDelta,
    required this.onEnd,
    this.axis = Axis.horizontal,
  });

  final String label;
  final ValueChanged<double> onDelta;
  final VoidCallback onEnd;
  final Axis axis;

  @override
  State<WorkbenchResizeSeam> createState() => _WorkbenchResizeSeamState();
}

class _WorkbenchResizeSeamState extends State<WorkbenchResizeSeam> {
  bool _hovered = false, _focused = false, _dragging = false;
  Offset? _dragPosition;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    final active = _hovered || _focused || _dragging;
    final across = widget.axis == Axis.horizontal;
    void start(DragStartDetails event) {
      _dragPosition = event.globalPosition;
      setState(() => _dragging = true);
    }

    void update(DragUpdateDetails event) {
      final current = event.globalPosition;
      final delta = current - (_dragPosition ?? current);
      _dragPosition = current;
      widget.onDelta(across ? delta.dx : delta.dy);
    }

    void end(DragEndDetails _) => _finish();
    return Focus(
      onFocusChange: (focused) => setState(() => _focused = focused),
      onKeyEvent: (_, event) {
        if (event is KeyUpEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        final less = across
            ? LogicalKeyboardKey.arrowLeft
            : LogicalKeyboardKey.arrowUp;
        final more = across
            ? LogicalKeyboardKey.arrowRight
            : LogicalKeyboardKey.arrowDown;
        if (key != less && key != more) {
          return KeyEventResult.ignored;
        }
        widget.onDelta(key == less ? -12 : 12);
        widget.onEnd();
        return KeyEventResult.handled;
      },
      child: Semantics(
        label: widget.label,
        onIncrease: () {
          widget.onDelta(12);
          widget.onEnd();
        },
        onDecrease: () {
          widget.onDelta(-12);
          widget.onEnd();
        },
        child: MouseRegion(
          cursor: across
              ? SystemMouseCursors.resizeColumn
              : SystemMouseCursors.resizeRow,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onHorizontalDragStart: across ? start : null,
            onHorizontalDragUpdate: across ? update : null,
            onHorizontalDragEnd: across ? end : null,
            onHorizontalDragCancel: across ? _finish : null,
            onVerticalDragStart: across ? null : start,
            onVerticalDragUpdate: across ? null : update,
            onVerticalDragEnd: across ? null : end,
            onVerticalDragCancel: across ? null : _finish,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: across ? Alignment.centerLeft : Alignment.topCenter,
                  end: across ? Alignment.centerRight : Alignment.bottomCenter,
                  stops: const [0, .43, .52, 1],
                  colors: [
                    Colors.transparent,
                    color.shadow.withValues(alpha: .075),
                    active
                        ? color.primary.withValues(alpha: .62)
                        : color.shadow.withValues(alpha: .10),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _finish() {
    _dragPosition = null;
    setState(() => _dragging = false);
    widget.onEnd();
  }
}
