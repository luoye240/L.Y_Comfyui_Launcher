/// Parse the entire tool call before switching tabs or changing any controls.
Map<String, String> parseWorkbenchAgentSettings(
  String spec, {
  required int pass,
  Set<String>? slots,
  Iterable<String> samplers = const [],
  Iterable<String> schedulers = const [],
}) {
  final result = <String, String>{};
  for (final token in spec.trim().split(RegExp(r'\s+'))) {
    final i = token.indexOf('=');
    if (i <= 0 || i == token.length - 1) throw FormatException(token);
    final key = token.substring(0, i).toLowerCase();
    final value = token.substring(i + 1);
    if (result.containsKey(key)) throw FormatException(key);
    bool supported(String id) => slots == null || slots.contains(id);
    final valid = switch (key) {
      'dual' =>
        const {
              'on',
              'true',
              '1',
              'off',
              'false',
              '0',
            }.contains(value.toLowerCase()) &&
            (pass != 2 ||
                !const {'off', 'false', '0'}.contains(value.toLowerCase())),
      'size' =>
        supported('width') &&
            supported('height') &&
            RegExp(r'^[1-9]\d*[xX][1-9]\d*$').hasMatch(value) &&
            value
                .toLowerCase()
                .split('x')
                .every((v) => int.tryParse(v) != null),
      'steps' => supported(key) && (int.tryParse(value) ?? 0) > 0,
      'cfg' =>
        supported(key) &&
            (double.tryParse(value)?.isFinite ?? false) &&
            double.parse(value) >= 0,
      'sampler' =>
        supported(key) && (samplers.isEmpty || samplers.contains(value)),
      'scheduler' =>
        supported(key) && (schedulers.isEmpty || schedulers.contains(value)),
      _ => false,
    };
    if (!valid) throw FormatException(key);
    result[key] = value;
  }
  return result;
}
