import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';

void main(List<String> arguments) {
  final machine = switch (Abi.current()) {
    Abi.linuxArm64 => ElfMachine.arm64,
    Abi.linuxX64 => ElfMachine.x64,
    _ => throw UnsupportedError('Linux target required'),
  };
  final services = <String, String>{
    'probe_copy': 'memcpy',
    'probe_fill': 'memset',
    'probe_try': 'pthread_mutex_trylock',
    'probe_exchange': 'linux.exchange',
    'probe_acquire': 'linux.acquire',
    'probe_map': 'mmap',
    'probe_release': 'munmap',
    'probe_write': 'write',
  };
  final code = NativeObject(
    TextSection.assemble([linuxByteTransfer(machine, 'linux.move')]),
    externals: services.values,
    exports: {...services, 'probe_move': 'linux.move'},
  );
  final bound = code.including([
    for (final name in services.values) linuxLeaf(machine, name, name)!,
  ]);
  if (bound.externals.isNotEmpty) throw StateError('${bound.externals}');
  File(arguments.single).writeAsBytesSync(writeElfObject(bound, machine));
}
