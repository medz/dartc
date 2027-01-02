part of '../dartc_windows.dart';

/// Windows on the processors of [machine].
final class WindowsPlatform(final CoffMachine machine) implements Platform {
  @override
  int get pageBytes => _pageBytes;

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
  }) => linkPe(
    code,
    machine,
    entry: entry,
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
  }) =>
      linkPeLibrary(code, machine, name: file, namesFunctions: namesFunctions);

  @override
  Uint8List writeObject(NativeObject code) => writeCoffObject(code, machine);

  @override
  Uint8List writeArchive(
    Uint8List object,
    String file,
    Iterable<String> names,
  ) => writeCoffArchive(object, '$file.obj', names);

  /// The linkers of Windows read an import library, not the DLL.
  @override
  Uint8List? writeLinkedNames(String file, Iterable<String> names) =>
      writeImportLibrary(machine, file, names);

  @override
  InputLibrary readInput(Uint8List Function() bytes, String name) =>
      InputLibrary(name, () => readCoffInput(bytes(), name, machine));

  @override
  InputLink chooseFrom(List<InputLibrary> libraries) => InputLink(
    [...libraries, _helpers(machine)],
    const {},
    isArm64: machine == .arm64,
    placeOf: (name) => _placeInWindows(name, machine),
  );
}
