import 'package:flutter/material.dart';

import '../studio/studio_view_model.dart';

const double mascotRoom = 0;
const double mascotOverhang = 0;

class MascotPerch extends StatelessWidget {
  const MascotPerch({super.key, required this.anchor, this.chat});

  final GlobalKey anchor;
  final StudioViewModel? chat;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
