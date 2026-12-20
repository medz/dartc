import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:dartc_aarch64/dartc_aarch64.dart' as arm;
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/verify.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart' as x64;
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
    'probe_map': 'mmap',
    'probe_release': 'munmap',
    'probe_write': 'write',
  };
  const id = (library: 'witness', name: 'acquire');
  final f = WordBuilder(id), b = f.block(1);
  b.end = Return(b.add(LoadAcquire32(b.parameters.single)));
  final body = f.finish();
  verifyLir(body, const {});
  String label(Declaration id) => id.name;
  final acquire = switch (machine) {
    .arm64 => arm.compileFunction(body, id.name, label),
    .x64 => x64.compileFunction(body, id.name, label),
  };
  final code = NativeObject(
    TextSection.assemble([linuxByteTransfer(machine, 'linux.move'), acquire]),
    externals: services.values,
    exports: {
      ...services,
      'probe_move': 'linux.move',
      'probe_acquire': id.name,
    },
  );
  final bound = code.including([
    for (final name in services.values) linuxLeaf(machine, name, name)!,
  ]);
  if (bound.externals.isNotEmpty) throw StateError('${bound.externals}');
  File(arguments.single).writeAsBytesSync(writeElfObject(bound, machine));
}
