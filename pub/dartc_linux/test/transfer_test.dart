import 'dart:ffi';
import 'dart:io';

import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:test/test.dart';

typedef _Buffer = Pointer<Uint8>;
typedef _Move = _Buffer Function(_Buffer, _Buffer, Size);
typedef _Moves = _Buffer Function(_Buffer, _Buffer, int);
typedef _Fill = _Buffer Function(_Buffer, Int32, Size);
typedef _Fills = _Buffer Function(_Buffer, int, int);

/// Around every size at which a transfer changes how it moves bytes.
const _lengths = [
  ...[0, 1, 2, 3, 4, 7, 8, 15, 16, 17],
  ...[32, 33, 64, 65, 96, 97, 129, 272, 273, 600],
];

void main() {
  if (!Platform.isLinux) return;

  for (final few in ['', if (Abi.current() == .linuxArm64) ' few']) {
    test(
      'a transfer of$few bytes preserves its neighbours and returns its target',
      () {
        final library = _library();
        final move = library.lookupFunction<_Move, _Moves>(
          few.isEmpty ? 'transfer' : 'transferFew',
        );

        // The host lends the same storage as source and destination. Check
        // every byte, including neighbours on either side of the destination.
        final host = DynamicLibrary.process();
        final allocate = host
            .lookupFunction<_Buffer Function(Size), _Buffer Function(int)>(
              'malloc',
            );
        final release = host
            .lookupFunction<Void Function(_Buffer), void Function(_Buffer)>(
              'free',
            );
        final original = List.generate(1024, (i) => i * 131 + (i >> 8) & 255);
        final memory = allocate(original.length);
        addTearDown(() => release(memory));
        final bytes = memory.asTypedList(original.length);
        final fill = library.lookupFunction<_Fill, _Fills>(
          few.isEmpty ? 'fill' : 'fillFew',
        );
        for (final length in _lengths) {
          for (final (value, byte) in [(-257, 255), (256, 0)]) {
            bytes.setAll(0, original);
            expect(fill(memory + 5, value, length), memory + 5);
            expect(
              bytes,
              [...original]..fillRange(5, 5 + length, byte),
              reason: 'fill $length with $byte',
            );
          }
        }
        for (final delta in [-65, -16, -1, 0, 1, 16, 65]) {
          for (final length in _lengths) {
            final from = delta < 0 ? 1 - delta : 1, to = from + delta;
            bytes.setAll(0, original);
            expect(move(memory + to, memory + from, length), memory + to);
            final expected = [...original]
              ..setRange(to, to + length, original, from);
            expect(bytes, expected, reason: 'shift $delta, length $length');
          }
        }
      },
    );
  }
}

DynamicLibrary _library() {
  final machine = switch (Abi.current()) {
    Abi.linuxArm64 => ElfMachine.arm64,
    Abi.linuxX64 => ElfMachine.x64,
    final other => throw UnsupportedError('$other'),
  };
  final object = NativeObject(
    TextSection.assemble([
      linuxByteTransfer(machine, 'move'),
      linuxLeaf(machine, 'memset', 'set')!,
      if (machine == .arm64) ...[
        fewBytes('few.move', 'move', fill: false),
        fewBytes('few.set', 'set', fill: true),
      ],
    ]),
    exports: {
      'transfer': 'move',
      'fill': 'set',
      if (machine == .arm64) ...{
        'transferFew': 'few.move',
        'fillFew': 'few.set',
      },
    },
    zeroFill: const {linuxVectors: 4},
  );
  final dir = Directory.systemTemp.createTempSync('dartc-transfer-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final file = File('${dir.path}/transfer.so')
    ..writeAsBytesSync(
      linkElfLibrary(object, machine, .glibc, name: 'transfer.so'),
    );
  final library = DynamicLibrary.open(file.path);
  addTearDown(library.close);
  return library;
}
