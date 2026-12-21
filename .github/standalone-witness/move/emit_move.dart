import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';

void main(List<String> args) {
  final machine = switch (Abi.current()) {
    Abi.linuxArm64 => ElfMachine.arm64,
    Abi.linuxX64 => ElfMachine.x64,
    _ => throw UnsupportedError('a native Linux machine is required'),
  };
  final fill = linuxLeaf(machine, 'memset', 'linux.local.memset')!;
  File('${args.single}.fill').writeAsBytesSync(fill.code);
  final move = linuxByteTransfer(machine, 'linux.move');
  final image = NativeObject(
    TextSection.assemble([move]),
    exports: const {'move_bytes': 'linux.move'},
  );
  File(args.single).writeAsBytesSync(writeElfObject(image, machine));
  File('${args.single}.bin').writeAsBytesSync(move.code);
}
