import 'dart:io';

File integrationFixture(String relativePath) {
  for (final base in [
    'test/fixtures/integration',
    'apps/ManyMath/test/fixtures/integration',
  ]) {
    final file = File('$base/$relativePath');
    if (file.existsSync()) return file;
  }
  throw StateError('Missing owned integration fixture: $relativePath');
}

/// A file of the app package, found whether tests run from the package or
/// from the repository root, as CI runs them.
/// The repository root has a pubspec.yaml of its own, so this checks for the
/// app directory instead of for the file.
File appFile(String relativePath) {
  final base = Directory('apps/ManyMath').existsSync() ? 'apps/ManyMath' : '.';
  return File('$base/$relativePath');
}

File? nativeRatexLibrary() {
  final path = Platform.environment['RATEX_LIB'];
  if (path == null || path.isEmpty) return null;
  final library = File(path);
  if (!library.existsSync()) {
    throw StateError('RATEX_LIB does not identify a built renderer: $path');
  }
  return library;
}
