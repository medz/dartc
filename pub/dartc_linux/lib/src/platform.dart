part of '../dartc_linux.dart';

/// Linux and Android on the processors of [machine], with the C library
/// [library] for what a shared library imports.
final class LinuxPlatform(final ElfMachine machine, final CLibrary library)
    implements Platform {
  @override
  int get pageBytes => machine == .arm64 ? 1 << 16 : 1 << 12;

  @override
  int signatureBytes(int length, String name) => 0;

  @override
  Uint8List signModule(ByteImage module, String name, int codeBytes) =>
      module.bytes;

  @override
  ByteImage linkCommand(
    NativeObject code, {
    required String entry,
    required String identifier,
    required bool namesFunctions,
    bool hasThreadWord = false,
    OverlayOutput? overlays,
    LinkedOutput? onLinked,
  }) => linkLinuxCommand(
    code,
    machine,
    main: entry,
    namesFunctions: namesFunctions,
    hasThreadWord: hasThreadWord,
    overlays: overlays,
    onLinked: onLinked,
  );

  @override
  Uint8List linkLibrary(
    NativeObject code, {
    required String file,
    required String loadName,
    required bool namesFunctions,
  }) => linkElfLibrary(
    code,
    machine,
    library,
    name: file,
    namesFunctions: namesFunctions,
  );

  @override
  Uint8List writeObject(NativeObject code) => writeElfObject(code, machine);

  @override
  Uint8List writeArchive(
    Uint8List object,
    String file,
    Iterable<String> names,
  ) => writeElfArchive(object, '$file.o', names);

  @override
  Uint8List? writeLinkedNames(String file, Iterable<String> names) => null;

  @override
  InputLibrary readInput(Uint8List Function() bytes, String name) =>
      InputLibrary(name, () => readElfInput(bytes(), name, machine));

  @override
  InputLink chooseFrom(List<InputLibrary> libraries) =>
      InputLink(libraries, linuxVariables, isArm64: machine == .arm64);
}
