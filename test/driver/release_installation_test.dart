import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/image.dart';
import 'package:dartc_compiler/lir.dart' show textSymbol;
import 'package:test/test.dart';

import '../../hook/src/host.dart';
import '../../hook/src/lzma2.dart';
import '../../hook/src/memory.dart';
import '../../hook/src/prelink.dart';
import '../../hook/src/unpack.dart';
import '../../tool/src/distribution/boot/sha.dart';
import '../../tool/src/distribution/boot/sha_arm64.dart';
import '../../tool/src/distribution/decoder.dart';
import '../../tool/src/distribution/install_recipe.dart';
import '../../tool/src/distribution/release_image.dart';
import '../../tool/src/distribution/resource.dart';
import '../../tool/src/distribution/wire.dart';

/// One stored LZMA2 chunk in the same container the release linker uses.
Uint8List _stored(Uint8List bytes) {
  final n = bytes.length - 1;
  return Uint8List.fromList([1, n >> 8, n & 255, ...bytes, 0]);
}

EmittedCode _program(Target target) {
  final arm = target.architecture == Architecture.arm64;
  final bytes = Uint8List.fromList(arm ? [0xc0, 3, 0x5f, 0xd6] : [0xc3]);
  return EmittedCode(
    bytes,
    {textSymbol: 0, 'invoke': 0},
    [],
    data: {
      'message': Uint8List.fromList([1, 2, 3]),
    },
    tables: {
      'table': ['invoke'],
    },
    objects: {
      'constant': EmittedObject(Uint8List(16), {0: 'message'}, writable: false),
      'first': EmittedObject(Uint8List(16), {0: 'constant'}, writable: true),
      'zeros': EmittedObject(Uint8List(98304), {}, writable: true),
    },
    exports: {'dartc_invoke': 'invoke'},
    architecture: target.architecture,
  );
}

/// Apple Silicon also implements the ARMv8 SHA2 instructions. Exercise the
/// native kernel on the default test host, including the two-block padding.
void _checkArmDigest(Directory work) {
  final code = EmittedCode(
    armSha256(),
    {textSymbol: 0, sha2: 0},
    [],
    exports: {'digest': sha2},
  );
  final file = File.fromUri(work.uri.resolve('sha.dylib'))
    ..writeAsBytesSync(
      linkMachoLibrary(code, name: 'sha.dylib', identifier: 'sha.dylib'),
    );
  _checkDigest(file, 'digest');
}

typedef _Verify = Int64 Function(IntPtr, IntPtr, IntPtr, IntPtr);

void _checkDigest(File file, String symbol) {
  final library = DynamicLibrary.open(file.absolute.path);
  final memory = allocateBytes(4096);
  try {
    final verify = library
        .lookupFunction<_Verify, int Function(int, int, int, int)>(symbol);
    final keys = memory + 2048, expected = keys + 288;
    keys.asTypedList(288).setAll(0, leWords([...k, ...iv]));
    for (final size in [0, 39, 40, 512]) {
      final input = ResourceWire.raw(
        Uint8List.fromList(List.generate(size, (i) => i & 255)),
      );
      memory.asTypedList(input.bytes.length).setAll(0, input.bytes);
      expected.asTypedList(32).setAll(0, digestWords(input.digest.bytes));
      expect(
        verify(
          memory.address,
          memory.address + input.bytes.length,
          keys.address,
          expected.address,
        ),
        1,
      );
      expected.value ^= 1;
      expect(
        verify(
          memory.address,
          memory.address + input.bytes.length,
          keys.address,
          expected.address,
        ),
        0,
      );
    }
  } finally {
    freeBytes(memory);
    library.close();
  }
}

void main() {
  test('Linux uses the host LZMA2 decoder for a cross install', () {
    final host = InstallHost(null);
    addTearDown(host.close);
    bool provides(DynamicLibrary library) =>
        library.providesSymbol('lzma_raw_buffer_decode') &&
        library.providesSymbol('lzma_properties_decode') &&
        library.providesSymbol('lzma_filters_free');
    var available = provides(DynamicLibrary.process());
    if (!available &&
        (Abi.current() == Abi.linuxArm64 || Abi.current() == Abi.linuxX64)) {
      try {
        final library = DynamicLibrary.open('liblzma.so.5');
        available = provides(library);
        library.close();
      } on ArgumentError {
        // Hosts without liblzma use the Dart decoder.
      }
    }
    expect(host.decode == lzDecode, !(sizeOf<IntPtr>() == 8 && available));
  }, testOn: 'linux');

  test(
    'installation reproduces the signed and relocated library on each host',
    () async {
      final work = await Directory('.dart_tool').createTemp('dartc-install-');
      addTearDown(() => work.delete(recursive: true));
      if (hostTarget == Target.macosArm64) _checkArmDigest(work);
      final decoder = await File('hook/src/lzma2.dart').readAsString();
      for (final target in Target.values) {
        final native = _program(target);
        final resources = CompilerResource.pack([
          ShareableImage(target, native, Uint8List(0)),
        ], MethodBodies(Uint8List(0), []));
        final raw = ResourceWire.raw(resources.pool);
        // The writable zero pages intentionally extend beyond the file-backed
        // data region. They are allocated by the loader on both Mach-O and ELF.
        final encoded = BytesBuilder();
        for (var i = 0; i < 3; i++) {
          final at = raw.bytes.length * i ~/ 3;
          final end = raw.bytes.length * (i + 1) ~/ 3;
          final chunk = _stored(Uint8List.sublistView(raw.bytes, at, end));
          encoded.add(Uint8List.sublistView(chunk, 0, chunk.length - 1));
        }
        encoded.addByte(0);
        final packed = ResourceWire.packed(encoded.takeBytes(), raw);
        final machine = await compileResourceDecoder(
          target,
          await packagedSdk(target),
          decoder,
          work,
        );
        final core = ReleaseImage(
          resources,
          raw,
          packed,
        ).sharedLibrary(native, target, machine);
        if (target == hostTarget && target.system == OperatingSystem.linux) {
          final library = File.fromUri(work.uri.resolve('libdartc.so'))
            ..writeAsBytesSync(core);
          _checkDigest(library, 'dartc_install_verify');
        }
        final reference = target.system == OperatingSystem.macos
            ? linkMachoLibrary(
                native,
                name: '@rpath/libdartc.dylib',
                identifier: 'libdartc.dylib',
              )
            : linkElfLibrary(native, name: 'libdartc.so');
        final recipe = installationRecipe(
          target,
          native,
          resources.hosts[target]!,
          rawLibrary: core,
          linkedLibrary: reference,
        );
        final install = InstallHost(null);
        final restored = await withPool(packed.bytes, install, () => recipe, (
          pool,
          plan,
        ) {
          final result = prelink(core, pool, plan, verifies: install.verifies);
          plan[5] ^= 1;
          expect(
            () => prelink(core, pool, plan, verifies: install.verifies),
            throwsFormatException,
          );
          return result;
        });
        expect(restored, orderedEquals(reference), reason: target.label);
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
