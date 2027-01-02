import 'dart:io' show File;
import 'dart:typed_data';

import 'package:dartc/compiler.dart' show LibraryKind, Target;
import 'package:dartc_aarch64/dartc_aarch64.dart' show Arm64Isa;
import 'package:dartc_assets/dartc_assets.dart';
import 'package:dartc_ffi/dartc_ffi.dart' show TargetKernel;
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/dartc_isa.dart' show Isa;
import 'package:dartc_linker/dartc_linker.dart' show LinkedOutput, Platform;
import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_linux/services.dart' show LinuxServices;
import 'package:dartc_macos/dartc_macos.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:dartc_runtime/search_path.dart';
import 'package:dartc_windows/dartc_windows.dart';
import 'package:dartc_windows/services.dart' show WindowsServices;
import 'package:dartc_x86_64/dartc_x86_64.dart' show X64Isa;

/// What tells the instruction set of [target] from the others.
Isa isaOf(Target target) => _isas[target] ??= switch (target.architecture) {
  .arm64 => Arm64Isa(
    // Every processor that runs macOS or iOS has the atomic instructions
    // and those for ciphers.
    lse: target.kernel == .darwin,
    ciphers: target.kernel == .darwin,
    isWindows: target.kernel == .windows,
    packs: target.kernel == .linux,
    // Only dartc's Mach-O layout starts the heap state on a page. A host
    // linker places it anywhere, so each access names its low bits.
    pageStarts: target.kernel == .darwin ? const {heapState} : const {},
  ),
  .x64 => X64Isa(target.kernel == .windows ? .windows : .systemV),
};

final _isas = <Target, Isa>{};

/// The code of [function] for programs.
List<Fragment> emitProgramFunction(
  Target target,
  LirFunction function,
  String symbol,
  String Function(Declaration) symbolOf, {
  Map<String, int> isolated = const {},
  bool hostLinked = false,
}) => isaOf(target).compileChoices(
  function,
  symbol,
  symbolOf,
  isolated: isolated,
  hostLinked: hostLinked,
);

Fragment emitNativeFunction(
  Target target,
  LirFunction function,
  String symbol,
  String Function(Declaration) symbolOf, {
  Map<String, int> isolated = const {},
  bool hostLinked = false,
}) => isaOf(target).compile(
  function,
  symbol,
  symbolOf,
  isolated: isolated,
  hostLinked: hostLinked,
);

Host hostOf(Target target) => switch (target.kernel) {
  .darwin => .darwin,
  .linux => .linux,
  .windows => .windows,
};

ElfMachine? elfMachineFor(Target target) =>
    switch ((target.kernel, target.architecture)) {
      (.darwin || .windows, _) => null,
      (.linux, .arm64) => .arm64,
      (.linux, .x64) => .x64,
    };

/// What tells the system of [target] from the others where files are written.
Platform platformOf(Target target) =>
    _platforms[target] ??= switch (target.kernel) {
      .linux => LinuxPlatform(
        elfMachineFor(target)!,
        target.system == .android ? .bionic : .glibc,
      ),
      .darwin => MacosPlatform(
        target.architecture == .arm64 ? .arm64 : .x64,
        switch (target.system) {
          .ios => .ios,
          .iosSimulator => .iosSimulator,
          .macos || .linux || .android || .windows => .macos,
        },
      ),
      .windows => WindowsPlatform(
        target.architecture == .arm64 ? .arm64 : .x64,
      ),
    };

final _platforms = <Target, Platform>{};

/// A mutex of Darwin's C library before its first use. Programs for the other
/// systems link none.
Uint8List darwinMutex({required bool recursive}) =>
    recursive ? macosRecursiveMutex() : macosMutex();

/// What [target] has in place of a C library, if its programs link none.
SystemServices? servicesOf(Target target) =>
    _services[target] ??= switch (target.kernel) {
      .linux => LinuxServices(linuxClockName(elfMachineFor(target)!)),
      .windows => const WindowsServices(),
      .darwin => null,
    };

final _services = <Target, SystemServices?>{};

/// The code of the service [name], if no function in LIR is it.
Fragment? serviceLeafFor(Target target, String name, String label) =>
    switch (elfMachineFor(target)) {
      final machine? => linuxLeaf(machine, name, label),
      null => null,
    };

Fragment? transferFor(Target target) => switch (elfMachineFor(target)) {
  final machine? => linuxByteTransfer(machine, 'linux.move'),
  null => null,
};

/// Moves or [fill]s up to 64 bytes, and leaves more to [longer].
Fragment fewBytesFor(String symbol, String longer, {required bool fill}) =>
    fewBytes(symbol, longer, fill: fill);

Map<String, int> transferStorage(Iterable<Relocation> code) =>
    linuxStorage(code);

/// The files with what a program loads while it runs, by name, and a list of
/// them in JSON: which of them each feature needs, their sizes and digests, and
/// what the program tells its own by.
final class ProgramModules(
  final Map<String, Uint8List> files,
  final String manifest,
);

/// A linked command can be streamed to a file or read as a single buffer. A
/// split one has [modules]. If its lines are noted, [debugFile] has them.
final class CommandImage._(
  final ByteImage _file,
  final ProgramModules? modules, [
  final Uint8List? debugFile,
]) {
  new ofBytes(Uint8List bytes) : this._(ByteImage([bytes], bytes.length), null);

  Stream<Uint8List> get stream => _file.stream;
  Uint8List get bytes => _file.bytes;
}

/// Links the executable for [target] from the program's native object.
///
/// [assets] names the libraries that the program opens. On macOS the
/// executable refuses to start if dyld would load others in their place.
CommandImage linkNativeExecutable(
  NativeObject code,
  Target target, {
  required String entry,
  required String identifier,
  required bool namesFunctions,
  bool hasThreadWord = false,
  AssetDemands? assets,
  ProgramModules Function(NativeObject, List<LinkedOverlay>)? modules,
  Uint8List? debugFile,
  LinkedOutput? onLinked,
}) {
  ProgramModules? files;
  final output = modules == null
      ? null
      : (NativeObject image, List<LinkedOverlay> overlays) {
          files = modules(image, overlays);
        };
  if (target.kernel == .darwin) {
    final libraries = assets?.bundledFor(target.label) ?? const {};
    if (libraries.isNotEmpty) {
      code = _withSearchCheck(code, target, entry, libraries);
      entry = searchPathEntry;
    }
  }
  final image = platformOf(target).linkCommand(
    code,
    entry: entry,
    identifier: identifier,
    namesFunctions: namesFunctions,
    hasThreadWord: hasThreadWord,
    overlays: output,
    onLinked: onLinked,
  );
  return ._(image, files, debugFile);
}

/// Every backend opens the libraries itself, so the check belongs to the
/// entry that their executables share.
NativeObject _withSearchCheck(
  NativeObject code,
  Target target,
  String entry,
  Map<String, String> libraries,
) {
  final (:functions, :constants) = guardSearchPath(libraries);
  // The x64 name without a suffix has 32-bit inode numbers.
  final status = target.architecture == .x64 ? r'stat$INODE64' : 'stat';
  String symbol(Declaration id) => switch (id) {
    guardedEntry => entry,
    fileStatus => status,
    _ => searchPathSymbol(id),
  };
  return code.including(
    [
      for (final f in functions)
        emitNativeFunction(target, f, symbol(f.declaration), symbol),
    ],
    imports: searchPathImports.map(symbol),
    constants: constants,
  );
}

/// Relocatable objects keep references for the host linker. A shared
/// library resolves them here, using the same layout as an executable.
/// All of them include the local arithmetic definitions
/// requested by call relocations as in [linkNativeExecutable].
Uint8List writeNativeLibrary(
  NativeObject code,
  Target target,
  LibraryKind kind, {
  required String name,
  required bool namesFunctions,
  String? installName,
}) {
  final file = Uri.file(name).pathSegments.last;
  final platform = platformOf(target);
  if (kind == .shared) {
    return platform.linkLibrary(
      code,
      file: file,
      loadName: installName ?? File(name).absolute.path,
      namesFunctions: namesFunctions,
    );
  }
  final object = platform.writeObject(code);
  return kind == .object
      ? object
      : platform.writeArchive(object, file, code.exports.keys);
}

/// What linkers need to bind a program to the library called [name], if that is
/// shared and they do not read it itself.
Uint8List? writeLinkedNames(
  NativeObject code,
  Target target,
  LibraryKind kind,
  String name,
) => kind == .shared
    ? platformOf(target)
          .writeLinkedNames(Uri.file(name).pathSegments.last, code.exports.keys)
    : null;
