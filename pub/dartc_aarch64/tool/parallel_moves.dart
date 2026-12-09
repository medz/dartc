import 'dart:convert';
import 'dart:io';

import 'package:dartc_aarch64/dartc_aarch64.dart';
import 'package:dartc_aarch64/src/allocation.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_object/dartc_object.dart';

/// Writes a finite loop with one parallel assignment under register pressure.
void main(List<String> args) {
  final directory = args.single;
  const count = 30, wide = 0x123456789abcdef;
  const entry = BlockId(0), loop = BlockId(1), exit = BlockId(2);
  const input = ValueId(0), zero = ValueId(1), literal = ValueId(2);
  final values = [for (var i = 0; i < count; i++) ValueId(100 + i)];
  final next = [
    zero,
    values.first,
    for (var i = 2; i < count - 2; i++) values[i ^ 1],
    literal,
    values[count - 2],
  ];
  final initial = [input, for (var i = 1; i < count; i++) ValueId(3 + i)];
  // A positional checksum makes the order of the destinations observable.
  final sums = <(ValueId, WordOp)>[];
  var sum = values.first;
  for (final value in values.skip(1)) {
    final doubled = ValueId(200 + sums.length);
    sums.add((doubled, AddI64(sum, sum)));
    sum = ValueId(200 + sums.length);
    sums.add((sum, AddI64(doubled, value)));
  }
  final function = LirFunction(
    (library: 'moves', name: 'rotate'),
    [
      BasicBlock(
        entry,
        [input],
        [
          (zero, ConstI64(0)),
          (literal, ConstI64(wide)),
          for (var i = 1; i < count; i++) (initial[i], ConstI64(i)),
        ],
        Jump(Edge(loop, initial)),
      ),
      BasicBlock(
        loop,
        values,
        [],
        Branch(values.first, Edge(loop, next), Edge(exit)),
      ),
      BasicBlock(exit, [], sums, Return(sum)),
    ],
  );
  final fragment = compileFunction(function, 'rotate', (d) => d.name);
  File('$directory/moves.o')
      .writeAsBytesSync(writeMachoObject([fragment], {'rotate': 'rotate'}));
  final allocation = Allocation(function);
  String place(ValueId id) {
    final at = allocation.locations[id]!;
    return at.isRegister
        ? 'x${at.register}'
        : 's${allocation.saved.length + at.slot}';
  }

  File('$directory/plan.json').writeAsStringSync(
    jsonEncode([
      for (final (i, to) in values.indexed)
        [place(to), allocation.constants[next[i]] ?? place(next[i])],
    ]),
  );
}
