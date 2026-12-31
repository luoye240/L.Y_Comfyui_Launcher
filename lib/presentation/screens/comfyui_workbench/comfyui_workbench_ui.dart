import 'package:flutter/material.dart';

import '../../ui/kit/ui_colors.dart';
import '../../ui/kit/ui_controls.dart';
import '../../ui/kit/ui_text.dart';

/// Shared design-system tokens and compact controls for ComfyUI Workbench.
/// Aligns Workbench pages with the repository's minimalist `UiColors` /
/// `SettingsPageFrame` aesthetic: #F8F9FA canvas, #FFFFFF 12px cards with
/// 1px #E5E7EB borders, #111827/#6B7280/#9CA3AF text hierarchy, and #2563EB
/// accent blue.
abstract final class WorkbenchTokens {
  static const canvas = Color(0xFFF8F9FA);
  static const card = Colors.white;
  static const border = Color(0xFFE5E7EB);
  static const rowDivider = Color(0xFFF1F3F5);
  static const controlBg = Color(0xFFF3F4F6);
  static const ink = Color(0xFF111827);
  static const muted = Color(0xFF6B7280);
  static const faint = Color(0xFF9CA3AF);
  static const accent = Color(0xFF2563EB);
  static const danger = Color(0xFFDC2626);
  static const success = Color(0xFF16A34A);

  static const cardRadius = 12.0;
  static const controlRadius = 7.0;
}

/// Pure white 12px card with 1px #E5E7EB border and zero shadow.
class WorkbenchCard extends StatelessWidget {
  const WorkbenchCard({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.color,
    this.borderColor,
    this.borderWidth = 1,
    this.radius = WorkbenchTokens.cardRadius,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final Color? borderColor;
  final double borderWidth;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: color ?? WorkbenchTokens.card,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: borderColor ?? WorkbenchTokens.border,
          width: borderWidth,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: padding == EdgeInsets.zero
            ? child
            : Padding(padding: padding, child: child),
      ),
    );
  }
}

/// Small bold section header placed above a [WorkbenchCard].
class WorkbenchSectionHeader extends StatelessWidget {
  const WorkbenchSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: UiText.sans(
                    13.5,
                    weight: FontWeight.w600,
                    color: WorkbenchTokens.ink,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      subtitle!,
                      style: UiText.sans(
                        12,
                        color: WorkbenchTokens.muted,
                        height: 1.5,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
  }
}

/// Left-info / right-control row inside a [WorkbenchCard].
class WorkbenchSettingRow extends StatelessWidget {
  const WorkbenchSettingRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    required this.control,
    this.alignTop = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget control;
  final bool alignTop;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: alignTop
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 12)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: UiText.sans(
                    13,
                    weight: FontWeight.w500,
                    color: WorkbenchTokens.ink,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      subtitle!,
                      style: UiText.sans(
                        12,
                        color: WorkbenchTokens.muted,
                        height: 1.45,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 20),
          control,
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, child: row);
  }
}

/// Compact toggle row using the repository's 30x18 [UiSwitch] instead of
/// Material's chunky `SwitchListTile`.
class WorkbenchSwitchRow extends StatelessWidget {
  const WorkbenchSwitchRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.dense = false,
    this.padding,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool dense;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: Padding(
        padding:
            padding ??
            EdgeInsets.symmetric(
              horizontal: dense ? 10 : 20,
              vertical: dense ? 8 : 14,
            ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: UiText.sans(
                      dense ? 12 : 13,
                      weight: FontWeight.w500,
                      color: WorkbenchTokens.ink,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        subtitle!,
                        style: UiText.sans(
                          12,
                          color: WorkbenchTokens.muted,
                          height: 1.45,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Semantics(
              toggled: value,
              child: Opacity(
                opacity: onChanged == null ? 0.5 : 1,
                child: UiSwitch(value: value, width: 30, height: 18),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Minimalist input box without Material floating labels.
/// Places [label] cleanly above the 1px-bordered input when provided.
class WorkbenchLabeledField extends StatelessWidget {
  const WorkbenchLabeledField({
    super.key,
    this.fieldKey,
    this.label,
    this.controller,
    this.initialValue,
    this.hintText,
    this.helperText,
    this.errorText,
    this.enabled = true,
    this.obscureText = false,
    this.autofocus = false,
    this.enableSuggestions = true,
    this.autocorrect = true,
    this.minLines,
    this.maxLines = 1,
    this.maxLength,
    this.keyboardType,
    this.prefixIcon,
    this.trailing,
    this.onChanged,
    this.onSubmitted,
    this.onEditingComplete,
  });

  final Key? fieldKey;
  final String? label;
  final TextEditingController? controller;
  final String? initialValue;
  final String? hintText;
  final String? helperText;
  final String? errorText;
  final bool enabled;
  final bool obscureText;
  final bool autofocus;
  final bool enableSuggestions;
  final bool autocorrect;
  final int? minLines;
  final int? maxLines;
  final int? maxLength;
  final TextInputType? keyboardType;
  final Widget? prefixIcon;
  final Widget? trailing;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onEditingComplete;

  @override
  Widget build(BuildContext context) {
    final decoration = InputDecoration(
      isDense: true,
      filled: true,
      fillColor: enabled ? WorkbenchTokens.card : WorkbenchTokens.controlBg,
      hintText: hintText,
      hintStyle: UiText.sans(12.5, color: WorkbenchTokens.faint),
      helperText: helperText,
      helperStyle: UiText.sans(11.5, color: WorkbenchTokens.muted),
      errorText: errorText,
      counterText: maxLength != null ? '' : null,
      prefixIcon: prefixIcon,
      prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 32),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(WorkbenchTokens.controlRadius),
        borderSide: const BorderSide(color: WorkbenchTokens.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(WorkbenchTokens.controlRadius),
        borderSide: const BorderSide(color: WorkbenchTokens.border),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(WorkbenchTokens.controlRadius),
        borderSide: const BorderSide(color: WorkbenchTokens.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(WorkbenchTokens.controlRadius),
        borderSide: const BorderSide(color: WorkbenchTokens.accent, width: 1.2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(WorkbenchTokens.controlRadius),
        borderSide: const BorderSide(color: WorkbenchTokens.danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(WorkbenchTokens.controlRadius),
        borderSide: const BorderSide(color: WorkbenchTokens.danger, width: 1.2),
      ),
    );

    final field = initialValue != null
        ? TextFormField(
            key: fieldKey,
            initialValue: initialValue,
            enabled: enabled,
            obscureText: obscureText,
            autofocus: autofocus,
            enableSuggestions: enableSuggestions,
            autocorrect: autocorrect,
            minLines: minLines,
            maxLines: maxLines,
            maxLength: maxLength,
            keyboardType: keyboardType,
            style: UiText.sans(12.5, color: WorkbenchTokens.ink),
            decoration: decoration,
            onChanged: onChanged,
            onFieldSubmitted: onSubmitted,
          )
        : TextField(
            key: fieldKey,
            controller: controller,
            enabled: enabled,
            obscureText: obscureText,
            autofocus: autofocus,
            enableSuggestions: enableSuggestions,
            autocorrect: autocorrect,
            minLines: minLines,
            maxLines: maxLines,
            maxLength: maxLength,
            keyboardType: keyboardType,
            style: UiText.sans(12.5, color: WorkbenchTokens.ink),
            decoration: decoration,
            onChanged: onChanged,
            onSubmitted: onSubmitted,
            onEditingComplete: onEditingComplete,
          );

    if (label == null && trailing == null) return field;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Text(
              label!,
              style: UiText.sans(
                11.5,
                weight: FontWeight.w500,
                color: WorkbenchTokens.muted,
              ),
            ),
          ),
        if (trailing == null)
          field
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Expanded(child: field),
              trailing!,
            ],
          ),
      ],
    );
  }
}

/// Minimalist flat page header with Eyebrow, bold Title, optional Subtitle,
/// and optional right-aligned actions.
class WorkbenchPageHeader extends StatelessWidget {
  const WorkbenchPageHeader({
    super.key,
    required this.eyebrow,
    required this.title,
    this.subtitle,
    this.trailing,
    this.bottom,
    this.padding = const EdgeInsets.fromLTRB(24, 22, 24, 16),
    this.backgroundColor,
    this.showBorder = false,
  });

  final String eyebrow;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget? bottom;
  final EdgeInsetsGeometry padding;
  final Color? backgroundColor;
  final bool showBorder;

  @override
  Widget build(BuildContext context) {
    final c = context.ui;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: backgroundColor,
        border: showBorder
            ? const Border(bottom: BorderSide(color: WorkbenchTokens.border))
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      spacing: 8,
                      children: [
                        Container(width: 14, height: 1, color: c.strong),
                        Text(
                          eyebrow.toUpperCase(),
                          style: UiText.mono(
                            11,
                            weight: FontWeight.w500,
                            color: WorkbenchTokens.faint,
                            letterSpacing: 1.5,
                            height: 1.25,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      title,
                      style: UiText.sans(
                        24,
                        weight: FontWeight.w600,
                        color: WorkbenchTokens.ink,
                        height: 1.2,
                        letterSpacing: -0.24,
                      ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: UiText.sans(
                            13,
                            color: WorkbenchTokens.muted,
                            height: 1.45,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 16), trailing!],
            ],
          ),
          if (bottom != null) ...[const SizedBox(height: 14), bottom!],
        ],
      ),
    );
  }
}

/// Minimalist underline tab bar with a full-width 1px bottom line and a dark
/// 2px underline for the active tab.
class WorkbenchUnderlineTabBar<T> extends StatelessWidget {
  const WorkbenchUnderlineTabBar({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelected,
    this.trailing,
    this.expandTabs = false,
    this.padding = EdgeInsets.zero,
  });

  final List<({T value, String label, Key? key, bool enabled})> tabs;
  final T selected;
  final ValueChanged<T> onSelected;
  final Widget? trailing;
  final bool expandTabs;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    Widget buildTab(({T value, String label, Key? key, bool enabled}) item) {
      final selectedItem = item.value == selected;
      final tab = TextButton(
        key: item.key,
        onPressed: item.enabled ? () => onSelected(item.value) : null,
        style: TextButton.styleFrom(
          padding: EdgeInsets.zero,
          minimumSize: const Size(0, 34),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const RoundedRectangleBorder(),
          backgroundColor: Colors.transparent,
          foregroundColor: selectedItem
              ? WorkbenchTokens.ink
              : WorkbenchTokens.muted,
          disabledForegroundColor: WorkbenchTokens.faint,
        ),
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selectedItem ? WorkbenchTokens.ink : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Text(
            item.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: UiText.sans(
              12.5,
              weight: selectedItem ? FontWeight.w600 : FontWeight.w400,
              color: !item.enabled
                  ? WorkbenchTokens.faint
                  : selectedItem
                  ? WorkbenchTokens.ink
                  : WorkbenchTokens.muted,
            ),
          ),
        ),
      );
      return expandTabs ? Expanded(child: tab) : tab;
    }

    return Container(
      padding: padding,
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: WorkbenchTokens.border)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          for (final item in tabs) buildTab(item),
          if (!expandTabs) const Spacer(),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class WorkbenchPanelTab extends StatelessWidget {
  const WorkbenchPanelTab({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: TextButton(
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        backgroundColor: selected
            ? WorkbenchTokens.accent.withValues(alpha: .10)
            : null,
        foregroundColor: selected
            ? WorkbenchTokens.accent
            : WorkbenchTokens.muted,
        textStyle: UiText.sans(
          13,
          weight: selected ? FontWeight.w600 : FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(WorkbenchTokens.controlRadius),
        ),
      ),
      onPressed: onTap,
      child: Text(label),
    ),
  );
}
