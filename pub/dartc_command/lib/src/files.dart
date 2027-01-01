import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler.dart' show LibraryKind;
import 'package:dartc_packages/dartc_packages.dart' show publish, stagedFor;

/// Publish a complete file only after the last write and chmod succeed.
final class _Output(final String path) {
  final file = stagedFor(path);

  void finish(bool executable) {
    // The name alone tells it on Windows.
    if (executable && !Platform.isWindows) _makeExecutable(file);
    publish(file, path);
  }

  void discard() {
    if (file.existsSync()) file.deleteSync();
  }
}

/// Writes a file, replacing [output] only once it is complete.
void writeOutput(Uint8List bytes, String output, {required bool isExecutable}) {
  final staged = _Output(output);
  staged.file.parent.createSync(recursive: true);
  try {
    staged.file.writeAsBytesSync(bytes, flush: true);
    staged.finish(isExecutable);
  } finally {
    staged.discard();
  }
}

/// Writes a library to [output] and beside it [linkedNames], the import library
/// that linkers read in place of a shared library of Windows.
void writeLibrary(
  Uint8List library,
  Uint8List? linkedNames,
  String output,
  LibraryKind kind,
) {
  writeOutput(library, output, isExecutable: kind == .shared);
  if (linkedNames == null) return;
  final names = output.replaceFirst(
    RegExp(r'(\.dll)?$', caseSensitive: false),
    '.lib',
  );
  writeOutput(linkedNames, names, isExecutable: false);
}

/// Write the linked sections in order without collecting the file in memory.
Future<void> writeExecutable(Stream<Uint8List> sections, String output) async {
  final staged = _Output(output);
  staged.file.parent.createSync(recursive: true);
  try {
    final handle = staged.file.openSync(mode: .write);
    try {
      await for (final section in sections) {
        handle.writeFromSync(section);
      }
      handle.flushSync();
    } finally {
      handle.closeSync();
    }
    staged.finish(true);
  } finally {
    staged.discard();
  }
}

/// Writes an executable file, replacing [output] only once it is complete.
void writeProgram(Uint8List program, String output) =>
    writeOutput(program, output, isExecutable: true);

/// Lets everyone who can read [file] run it.
void _makeExecutable(File file) {
  Process.runSync('chmod', ['+x', file.absolute.path]);
  // A host that ignores the end of its children hides the exit code.
  if (file.statSync().mode & 0x40 == 0) {
    throw FileSystemException('Cannot be made executable', file.path);
  }
}

/// Deletes [directory], if that is possible: the program may have done it, and
/// its exit code tells more. Windows refuses it for a moment after a program has
/// ended, and longer if another one looks at its file.
Future<void> deleteSoon(Directory directory) async {
  for (var i = 0; i < (Platform.isWindows ? 20 : 1); i++) {
    try {
      return directory.deleteSync(recursive: true);
    } on FileSystemException {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

/// What changes with the file at [path].
String stateOf(String path) {
  final FileStat(:size, :modified) = FileStat.statSync(path);
  return '$size ${modified.microsecondsSinceEpoch}';
}
