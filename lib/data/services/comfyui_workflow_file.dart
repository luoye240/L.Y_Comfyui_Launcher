import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'metadata/unified_metadata_parser.dart';

const comfyUIWorkflowFileExtensions = ['json', 'png', 'webp', 'jpg', 'jpeg'];

enum ComfyUIWorkflowFileIssue implements Exception {
  unsupported,
  tooLarge,
  noWorkflow,
}

bool isComfyUIWorkflowFile(String path) {
  final extension = p.extension(path).toLowerCase();
  return extension.isNotEmpty &&
      comfyUIWorkflowFileExtensions.contains(extension.substring(1));
}

/// Image imports retain the selected graph as JSON in the workflow library.
Future<List<Uint8List>> readComfyUIWorkflowSources(String path) =>
    Isolate.run(() async {
      if (!isComfyUIWorkflowFile(path)) {
        throw ComfyUIWorkflowFileIssue.unsupported;
      }
      final isJson = p.extension(path).toLowerCase() == '.json';
      const graphLimit = 16 * 1024 * 1024;
      const imageLimit = 256 * 1024 * 1024;
      final limit = isJson ? graphLimit : imageLimit;
      final file = File(path);
      if (await file.length() > limit) throw ComfyUIWorkflowFileIssue.tooLarge;
      final content = BytesBuilder(copy: false);
      await for (final chunk in file.openRead()) {
        if (content.length + chunk.length > limit) {
          throw ComfyUIWorkflowFileIssue.tooLarge;
        }
        content.add(chunk);
      }
      final bytes = content.takeBytes();
      if (isJson) return [bytes];
      final metadata = UnifiedMetadataParser.extractComfyUIWorkflowText(
        bytes,
        maxTextBytes: graphLimit,
      );
      final sources = [
        for (final key in ['workflow', 'prompt'])
          if (metadata[key] case final text? when text.trim().isNotEmpty)
            utf8.encode(text),
      ];
      if (sources.isEmpty) throw ComfyUIWorkflowFileIssue.noWorkflow;
      return sources;
    });
