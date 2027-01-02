/// Links and signs Mach-O images.
library;

import 'dart:typed_data';

import 'package:dartc_linker/dartc_linker.dart' show LinkedOutput, Platform;
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/macho.dart' show readMachoInput;
import 'package:dartc_object/macho_archive.dart' as archive;

import 'src/executable.dart';
import 'src/format/code_signature.dart';

export 'src/executable.dart' show linkMacho, linkMachoLibrary, signCode;
export 'src/format/code_signature.dart' show codeSignatureSize;

/// Darwin's PTHREAD_MUTEX_INITIALIZER in `<pthread.h>`.
Uint8List macosMutex() =>
    Uint8List(64)..buffer.asByteData().setUint32(0, 0x32aaaba7, .little);

/// Darwin's PTHREAD_RECURSIVE_MUTEX_INITIALIZER in `<pthread.h>`.
Uint8List macosRecursiveMutex() =>
    Uint8List(64)..buffer.asByteData().setUint32(0, 0x32aaaba2, .little);

/// The systems of Apple on the processors of [machine]. An object tells which
/// [system] it is for.
final class MacosPlatform(
  final MachoMachine machine,
  final MachoPlatform system,
) implements Platform {
  @override
  int get pageBytes => machine.pageBytes;

  @override
  int signatureBytes(int length, String name) =>
      codeSignatureSize(length, name, machine);

  @override
  Uint8List signModule(ByteImage module, String name, int codeBytes) =>
      signCode(module, machine, identifier: name, textBytes: codeBytes);

  @override
  ByteImage linkCommand(
    NativeObject code, {
    required String entry,
    required String identifier,
    required bool namesFunctions,
    bool hasThreadWord = false,
    OverlayOutput? overlays,
    LinkedOutput? onLinked,
  }) => linkMacho(
    code,
    machine,
    entry: entry,
    identifier: identifier,
    namesFunctions: namesFunctions,
    overlays: overlays,
    onLinked: onLinked,
  );

  @override
  Uint8List linkLibrary(
    NativeObject code, {
    required String file,
    required String loadName,
    required bool namesFunctions,
  }) => linkMachoLibrary(
    code,
    machine,
    name: loadName,
    identifier: file,
    namesFunctions: namesFunctions,
  );

  @override
  Uint8List writeObject(NativeObject code) =>
      writeMachoObject(code, machine, system);

  @override
  Uint8List writeArchive(
    Uint8List object,
    String file,
    Iterable<String> names,
  ) => archive.writeArchive(object, '$file.o', names);

  @override
  Uint8List? writeLinkedNames(String file, Iterable<String> names) => null;

  @override
  InputLibrary readInput(Uint8List Function() bytes, String name) =>
      InputLibrary(name, () => readMachoInput(bytes(), name, machine));

  @override
  InputLink chooseFrom(List<InputLibrary> libraries) =>
      // Compilers never build in the address of what the system has.
      InputLink(libraries, const {}, isArm64: machine == .arm64);
}
