import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';

void main(List<String> args) {
  final machine = switch (Abi.current()) {
    Abi.linuxArm64 => ElfMachine.arm64,
    Abi.linuxX64 => ElfMachine.x64,
    _ => throw UnsupportedError('native Linux required'),
  };
  for (final name in ['memcpy', 'memset']) {
    final leaf = linuxLeaf(machine, name, name)!;
    final obj = NativeObject(
      TextSection.assemble([leaf]),
      exports: {'transfer': name},
    );
    final path = '${args.single}/$name';
    File('$path.o').writeAsBytesSync(writeElfObject(obj, machine));
    File('$path.bin').writeAsBytesSync(leaf.code);
  }
}
