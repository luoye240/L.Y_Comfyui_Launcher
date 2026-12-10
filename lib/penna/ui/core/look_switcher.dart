import 'package:flutter/material.dart';

import '../../data/models/app_config.dart';
import '../../data/services/config_service.dart';
import '../../l10n/l10n.dart';
import 'blur_veil.dart';
import 'theme.dart';

void applyLook(AppConfig cfg, {DateTime? now}) {
  PennaColors.useDark(
    cfg.darkAt(
      systemDark:
          WidgetsBinding.instance.platformDispatcher.platformBrightness ==
          Brightness.dark,
      now: now ?? DateTime.now(),
    ),
  );
  useLanguage(cfg.language);
  blurImages.value = cfg.blurImages;
}

Offset? lookRevealOrigin;

class LookSwitcher extends StatelessWidget {
  const LookSwitcher({
    super.key,
    required this.config,
    required this.child,
    this.now = DateTime.now,
  });

  final ConfigService config;
  final Widget child;
  final DateTime Function() now;

  @override
  Widget build(BuildContext context) => child;
}
