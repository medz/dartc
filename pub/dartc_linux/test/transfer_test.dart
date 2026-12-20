import 'dart:ffi';
import 'dart:io';

import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:test/test.dart';

typedef _Buffer = Pointer<Uint8>;
typedef _Move = _Buffer Function(_Buffer, _Buffer, Size);

void main() {
  if (!Platform.isLinux) return;

  test(
    'a byte transfer reads the original range and returns its destination',
    () {
      final machine = switch (Abi.current()) {
        Abi.linuxArm64 => ElfMachine.arm64,
        Abi.linuxX64 => ElfMachine.x64,
        final other => throw UnsupportedError('$other'),
      };
      final object = NativeObject(
        TextSection.assemble([linuxByteTransfer(machine, 'move')]),
        exports: const {'transfer': 'move'},
      );
      final dir = Directory.systemTemp.createTempSync('dartc-transfer-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File(
        '${dir.path}/transfer.so',
      )..writeAsBytesSync(linkElfLibrary(object, machine, name: 'transfer.so'));
      final library = DynamicLibrary.open(file.path);
      addTearDown(library.close);
      final move = library
          .lookupFunction<_Move, _Buffer Function(_Buffer, _Buffer, int)>(
            'transfer',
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
      final original = List.generate(256, (i) => i);
      final memory = allocate(original.length);
      addTearDown(() => release(memory));
      final bytes = memory.asTypedList(original.length);
      for (final delta in [-65, -16, -1, 0, 1, 16, 65]) {
        for (final length in [0, 1, 15, 16, 17, 63, 64, 65, 127, 128, 129]) {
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
