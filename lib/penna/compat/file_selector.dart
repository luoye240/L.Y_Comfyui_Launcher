import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

class XTypeGroup {
  const XTypeGroup({this.label, this.extensions});

  final String? label;
  final List<String>? extensions;
}

class XFile {
  XFile(this.path, {this.name = ''});

  final String path;
  final String name;

  Future<Uint8List> readAsBytes() => File(path).readAsBytes();
  Future<String> readAsString() => File(path).readAsString();
}

class FileSaveLocation {
  const FileSaveLocation(this.path);
  final String path;
}

List<String>? _extensions(List<XTypeGroup> groups) {
  final exts = <String>[
    for (final g in groups)
      if (g.extensions != null) ...g.extensions!,
  ];
  return exts.isEmpty ? null : exts;
}

Future<XFile?> openFile({List<XTypeGroup> acceptedTypeGroups = const []}) async {
  final exts = _extensions(acceptedTypeGroups);
  final result = await FilePicker.platform.pickFiles(
    type: exts == null ? FileType.any : FileType.custom,
    allowedExtensions: exts,
  );
  final path = result?.files.singleOrNull?.path;
  if (path == null) return null;
  return XFile(path, name: result!.files.single.name);
}

Future<List<XFile>> openFiles({
  List<XTypeGroup> acceptedTypeGroups = const [],
}) async {
  final exts = _extensions(acceptedTypeGroups);
  final result = await FilePicker.platform.pickFiles(
    allowMultiple: true,
    type: exts == null ? FileType.any : FileType.custom,
    allowedExtensions: exts,
  );
  if (result == null) return const [];
  return [
    for (final f in result.files)
      if (f.path != null) XFile(f.path!, name: f.name),
  ];
}

Future<FileSaveLocation?> getSaveLocation({
  String? suggestedName,
  List<XTypeGroup> acceptedTypeGroups = const [],
}) async {
  final exts = _extensions(acceptedTypeGroups);
  final path = await FilePicker.platform.saveFile(
    fileName: suggestedName,
    type: exts == null ? FileType.any : FileType.custom,
    allowedExtensions: exts,
  );
  return path == null ? null : FileSaveLocation(path);
}

Future<String?> getDirectoryPath({
  String? initialDirectory,
  String? confirmButtonText,
}) => FilePicker.platform.getDirectoryPath(
  initialDirectory: initialDirectory,
  dialogTitle: confirmButtonText,
);
