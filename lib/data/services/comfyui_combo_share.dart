import '../../core/comfyui/comfyui_lora_fingerprint.dart';
import 'comfyui_lora_combo.dart';

class ComboShare {
  ComboShare(ComfyUILoraCombo combo, ComfyUILoraFingerprintIndex index) {
    for (final member in combo.loras) {
      final name = member.name
          .replaceAll('\\', '/')
          .split('/')
          .last
          .replaceAll(RegExp(r'[\r\n\u2028\u2029]'), ' ');
      final explicit = normalizeComfyUILoraSha256(member.sha256);
      final cached = index.hashFor(member.name);
      final hash = explicit?.length == 64
          ? explicit!
          : cached?.length == 64 &&
                (explicit == null || cached!.startsWith(explicit))
          ? cached!
          : '';
      if (hash.isEmpty) missing.add(rows.length + 1);
      rows.add({
        'name': name,
        'sha256': hash,
        'model': member.modelStrength.toString(),
        'clip': member.clipStrength.toString(),
      });
    }
  }

  final rows = <Map<String, String>>[];
  final missing = <int>[];

  String text({bool encoded = true}) => rows
      .map(
        (row) => row.entries
            .map(
              (e) =>
                  '${e.key}=${encoded ? Uri.encodeQueryComponent(e.value) : e.value}',
            )
            .join('&'),
      )
      .join('\n');
}
