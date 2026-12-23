import 'dart:ffi' show Abi;

import 'package:dartc_aarch64/dartc_aarch64.dart' as arm64;
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_object/coff.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart' as x64;

/// What this process runs.
final CoffMachine thisMachine = Abi.current() == .windowsArm64 ? .arm64 : .x64;

Declaration named(String name) => Declaration(library: 'test', name: name);

/// The code of [functions], each by its own name.
TextSection compile(CoffMachine machine, List<LirFunction> functions) =>
    TextSection.assemble([
      for (final function in functions)
        switch (machine) {
          .x64 => x64.compileFunction(
            function,
            function.declaration.name,
            (d) => d.name,
            abi: .windows,
          ),
          .arm64 => arm64.compileFunction(
            function,
            function.declaration.name,
            (d) => d.name,
            isWindows: true,
          ),
        },
    ]);

extension Words on WordBlock {
  ValueId read(ValueId base, int offset) => add(LoadWord(base, .word, offset));

  void write(ValueId base, ValueId value) => add(StoreWord(base, value, .word));

  ValueId call(String name, List<ValueId> arguments) =>
      add(CallDirect(named(name), arguments));
}
