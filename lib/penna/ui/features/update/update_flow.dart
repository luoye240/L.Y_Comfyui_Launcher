import 'package:flutter/material.dart';

import '../../../data/services/config_service.dart';

Future<void> checkForUpdate(
  BuildContext context, {
  bool quiet = false,
  bool switching = false,
  String current = '1.0.0',
  String channel = 'main',
}) async {}

class UpdateCard extends StatelessWidget {
  const UpdateCard({super.key, required this.service});
  final ConfigService service;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class NavOrderCard extends StatelessWidget {
  const NavOrderCard({super.key, required this.service});
  final ConfigService service;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
