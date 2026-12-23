import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'options.dart';

// Calling these needs no process, so that the compiler can compile itself.
@Native<Pointer<Uint8> Function(Size)>(symbol: 'malloc')
external Pointer<Uint8> _allocate(int bytes);

@Native<Void Function(Pointer<Uint8>)>(symbol: 'free')
external void _release(Pointer<Uint8> bytes);

// Some systems take 16 bits, which are then those.
@Native<Int32 Function(Pointer<Uint8>, Uint32)>(symbol: 'chmod')
external int _changeMode(Pointer<Uint8> path, int mode);

/// Publish a complete file only after the last write and chmod succeed.
final class _Output(final String path) {
  final file = File('$path.tmp-$pid');

  void publish(bool executable) {
    // The name alone tells it on Windows.
    if (executable && !Platform.isWindows) _makeExecutable(file);
    file.renameSync(path);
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
    staged.publish(isExecutable);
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
    staged.publish(true);
  } finally {
    staged.discard();
  }
}

/// Writes an executable file, replacing [output] only once it is complete.
void writeProgram(Uint8List program, String output) =>
    writeOutput(program, output, isExecutable: true);

/// Lets everyone who can read [file] run it.
void _makeExecutable(File file) {
  final mode = file.statSync().mode & 0xfff;
  final text = utf8.encode(file.path);
  final path = _allocate(text.length + 1);
  if (path == nullptr) throw FileSystemException('No memory', file.path);
  try {
    path.asTypedList(text.length + 1)
      ..setAll(0, text)
      ..last = 0;
    if (_changeMode(path, mode | (mode & 0x124) >> 2) != 0) {
      throw FileSystemException('Cannot be made executable', file.path);
    }
  } finally {
    _release(path);
  }
}
