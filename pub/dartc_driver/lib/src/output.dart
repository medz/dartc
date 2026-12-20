import 'dart:io' show File;
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart' show LibraryKind, Target;
import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_macos/dartc_macos.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:dartc_object/macho_archive.dart';

ElfMachine? elfMachineFor(Target target) => switch (target) {
  .macosArm64 => null,
  .linuxArm64 => .arm64,
  .linuxX64 => .x64,
};

Uint8List mutexFor(Target target) => switch (elfMachineFor(target)) {
  final machine? => linuxMutex(machine),
  null => macosMutex(),
};

Uint8List recursiveMutexFor(Target target) => switch (elfMachineFor(target)) {
  final machine? => linuxRecursiveMutex(machine),
  null => macosRecursiveMutex(),
};

/// Only closed SSA images own their services. Code with a host prefix has
/// the prefix's ABI, including its allocation and thread conventions.
NativeObject closedObject(NativeObject code, Target target) =>
    switch (elfMachineFor(target)) {
      final machine? => bindLinuxServices(code, machine),
      null => code,
    };

Fragment? transferFor(Target target) => switch (elfMachineFor(target)) {
  final machine? => linuxByteTransfer(machine, 'linux.move'),
  null => null,
};

/// A linked command can be streamed to a file or read as a single buffer.
final class CommandImage._(final ByteImage _file, final int functions) {
  Stream<Uint8List> get stream => _file.stream;
  Uint8List get bytes => _file.bytes;
}

/// Links the executable for [target] from the program's native object.
CommandImage linkNativeExecutable(
  NativeObject code,
  Target target, {
  required String entry,
  required String identifier,
  required bool namesFunctions,
}) {
  final file = switch (elfMachineFor(target)) {
    final machine? => linkLinuxCommand(
      code,
      machine,
      main: entry,
      namesFunctions: namesFunctions,
    ),
    null => linkMacho(
      code,
      entry: entry,
      identifier: identifier,
      namesFunctions: namesFunctions,
    ),
  };
  return CommandImage._(
    file,
    code.functionNames.length + code.text.inlineOnly.length,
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
  final machine = elfMachineFor(target);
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
