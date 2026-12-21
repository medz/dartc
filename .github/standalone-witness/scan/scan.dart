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

Fragment stride(String shape, int bits) {
  final name = '${shape}_$bits';
  final f = WordBuilder((library: 'probe', name: name));
  final e = f.block(3);
  final [base, index, count] = e.parameters;
  final factor = e.number(-(1 << bits));
  if (shape == 'repeat') {
    final loop = f.block(2), step = f.block(), done = f.block();
    final [at, remaining] = loop.parameters;
    e.end = Jump(loop.edge([base, count]));
    loop.end = Branch(remaining, step.edge(), done.edge());
    // A single textual use can execute repeatedly across the back edge.
    final next = step.add(SubProductI64(at, index, factor));
    step.end = Jump(loop.edge([next, step.offset(remaining, -1)]));
    done.end = Return(at);
  } else {
    final first = shape == 'self' ? index : base;
    final scaled = e.add(SubProductI64(first, index, factor));
    e.end = Return(shape == 'live' ? e.add(AddI64(scaled, index)) : scaled);
  }
  final body = f.finish();
  verifyLir(body, const {});
  return compileFunction(body, name, (d) => d.name);
}

void main(List<String> args) {
  final functions = [
    for (final shape in ['stride', 'self', 'live', 'repeat'])
      for (final bits in [3, 4, 6, 30, 31]) stride(shape, bits),
    for (final mode in ['guard', 'other', 'zero', 'plain', 'join'])
      for (final trailing in [true, false]) scan(mode, trailing),
  ];
  final obj = NativeObject(
    TextSection.assemble(functions),
    exports: {for (final f in functions) f.symbol: f.symbol},
  );
  File(args.single).writeAsBytesSync(writeElfObject(obj, .x64));
}
