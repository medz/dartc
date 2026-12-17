import 'dart:io' show File;
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart' show LibraryKind, Target;
import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_macos/dartc_macos.dart';
import 'package:dartc_object/bytes.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:dartc_object/macho_archive.dart';

ElfMachine? _elf(Target target) => switch (target) {
  .macosArm64 => null,
  .linuxArm64 => .arm64,
  .linuxX64 => .x64,
};

Uint8List recursiveMutexFor(Target target) => switch (_elf(target)) {
  final machine? => linuxRecursiveMutex(machine),
  null => macosRecursiveMutex(),
};

/// Links the executable for [target] from the program's native object.
ByteImage linkNativeExecutable(
  NativeObject code,
  Target target, {
  required String entry,
  required String identifier,
  required bool namesFunctions,
}) {
  if (_elf(target) case final machine?) {
    return linkLinuxCommand(
      code,
      machine,
      main: entry,
      namesFunctions: namesFunctions,
    );
  }
  return linkMacho(
    code,
    entry: entry,
    identifier: identifier,
    namesFunctions: namesFunctions,
  );
}

/// Relocatable objects keep references for the host linker. A shared
/// library resolves them here, using the same layout as an executable.
Uint8List writeNativeLibrary(
  NativeObject code,
  Target target,
  LibraryKind kind, {
  required String name,
  required bool namesFunctions,
  String? installName,
}) {
  final file = Uri.file(name).pathSegments.last;
  final machine = _elf(target);
  if (kind == .shared) {
    return machine == null
        ? linkMachoLibrary(
            code,
            name: installName ?? File(name).absolute.path,
            identifier: file,
            namesFunctions: namesFunctions,
          )
        : linkElfLibrary(
            code,
            machine,
            name: file,
            namesFunctions: namesFunctions,
          );
  }
  final object = machine == null
      ? writeMachoObject(code)
      : writeElfObject(code, machine);
  if (kind == .object) return object;
  return machine == null
      ? writeArchive(object, '$file.o', code.exports.keys)
      : writeElfArchive(object, '$file.o', code.exports.keys);
}
