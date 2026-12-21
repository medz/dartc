import 'dart:io';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/verify.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';

Fragment scan(String shape, bool trailing) {
  final name = "${shape}_${trailing ? 'low' : 'high'}";
  final f = WordBuilder((library: 'probe', name: name));
  final e = f.block(2);
  final x = e.parameters.first, control = e.parameters.last;
  final inspect = shape == 'plain' ? e : f.block();
  if (shape != 'plain') {
    final stop = f.block();
    stop.end = Return(stop.number(73));
    e.end = switch (shape) {
      'other' => Branch(control, inspect.edge(), stop.edge()),
      'zero' => Branch(x, stop.edge(), inspect.edge()),
      'join' => () {
        final again = f.block();
        again.end = Branch(control, inspect.edge(), stop.edge());
        return Branch(x, inspect.edge(), again.edge());
      }(),
      'guard' => Branch(x, inspect.edge(), stop.edge()),
      _ => throw ArgumentError(shape),
    };
  }
  final count = inspect.add(CountZerosI64(x, trailing: trailing));
  inspect.end = Return(count);
  final body = f.finish();
  verifyLir(body, const {});
  return compileFunction(body, name, (d) => d.name);
}

void main(List<String> args) {
  final functions = [
    for (final mode in ['guard', 'other', 'zero', 'plain', 'join'])
      for (final trailing in [true, false]) scan(mode, trailing),
  ];
  final obj = NativeObject(
    TextSection.assemble(functions),
    exports: {for (final f in functions) f.symbol: f.symbol},
  );
  File(args.single).writeAsBytesSync(writeElfObject(obj, .x64));
}
