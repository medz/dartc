import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:dartc_aarch64/dartc_aarch64.dart' as arm;
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/verify.dart';
import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart' as x64;

void main(List<String> arguments) {
  final machine = switch (Abi.current()) {
    Abi.linuxArm64 => ElfMachine.arm64,
    Abi.linuxX64 => ElfMachine.x64,
    _ => throw UnsupportedError('Linux target required'),
  };
  final services = linuxServices(
    foreign: false,
    workers: false,
    resources: false,
    slots: true,
  );
  String label(Declaration id) => id.name;
  Fragment compile(Declaration id) {
    final f = services[id]!();
    verifyLir(f, linuxServiceCalls);
    return switch (machine) {
      .arm64 => arm.compileFunction(f, id.name, label),
      .x64 => x64.compileFunction(f, id.name, label),
    };
  }

  final text = TextSection.assemble([
    compile(nativeAllocate),
    compile(nativeFree),
    compile(services.keys.singleWhere((id) => id.name == 'mapAllocation')),
    for (final name in ['mmap', 'munmap']) linuxLeaf(machine, name, name)!,
  ]);
  for (final distance in [0, 8]) {
    final code = NativeObject(
      text,
      exports: const {'take': 'malloc', 'give': 'free'},
      zeroFill: {
        if (distance > 0) 'padding': distance,
        linuxNativeSlots: linuxNativeBytes,
      },
    );
    File('${arguments.single}-$distance.o')
        .writeAsBytesSync(writeElfObject(code, machine));
  }
}
