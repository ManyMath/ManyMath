import 'dart:io';

import 'package:file_selector/file_selector.dart';

Future<String?> saveTexFile(
  String fileName,
  String contents,
  XTypeGroup typeGroup,
  Future<bool> Function(String path) confirmReplace,
) async {
  final location = await getSaveLocation(
    suggestedName: fileName,
    acceptedTypeGroups: <XTypeGroup>[typeGroup],
  );
  if (location == null) return null;
  return writeTexFile(
    location.path,
    contents,
    confirmReplace,
    // The GTK save dialog replaces an existing file without asking; the
    // macOS and Windows dialogs ask first.
    dialogAsked: !Platform.isLinux,
  );
}

/// Writes [contents] to [path], first asking [confirmReplace] when a file is
/// already there and the save dialog did not ask. Null when the reader keeps
/// the existing file.
Future<String?> writeTexFile(
  String path,
  String contents,
  Future<bool> Function(String path) confirmReplace, {
  required bool dialogAsked,
}) async {
  final file = File(path);
  if (!dialogAsked && await file.exists() && !await confirmReplace(path)) {
    return null;
  }
  await file.writeAsString(contents, flush: true);
  return path;
}
