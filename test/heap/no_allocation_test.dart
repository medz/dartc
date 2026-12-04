import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/lower.dart';
import 'package:dartc_compiler/optimize.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';

/// What calls each function that [from] can call directly in [module], apart
/// from those in [beyond]; [from] itself has no caller.
Map<LirFunction, LirFunction?> _callers(
  LirModule module,
  LirFunction from,
  Set<String> beyond,
) {
  final named = {
    for (final function in module.functions) function.name: function,
  };
  final callers = <LirFunction, LirFunction?>{from: null};
  final pending = [from];
  while (pending.isNotEmpty) {
    final caller = pending.removeLast();
    for (final block in caller.blocks) {
      for (final instruction in [
        ...block.instructions,
        if (block.terminator case Invoke(:final call)) call,
      ]) {
        if (instruction case Call(:final symbol)
            when !beyond.contains(symbol) && named.containsKey(symbol)) {
          final target = named[symbol]!;
          if (callers.containsKey(target)) continue;
          callers[target] = caller;
          pending.add(target);
        }
      }
    }
  }
  return callers;
}

const _program = r'''
class Pair {
  final Object? left, right;
  Pair(this.left, this.right);
}

void main() {
  Object? last;
  for (var i = 0; i < 10; i++) {
    last = Pair(last, [i, '$i']);
  }
  print(last);
}
''';

void main() {
  test(
    'allocating and collecting allocate nothing and dispatch nothing',
    () async {
      final module = optimizeProgram(await translate(_program));
      late final Map<HirFunction, String> symbols;
      final lowered = lowerProgram(
        module,
        foldsLir: true,
        onSymbols: (given) => symbols = given,
      );
      // The hooks of the program run after a collection or where no memory is
      // left, where they may allocate.
      final hooks = {
        for (final MapEntry(:key, :value) in symbols.entries)
          if (key.name == 'afterCollection' ||
              key.name == 'throw OutOfMemoryError')
            value,
      };
      final allocate = lowered.functions.singleWhere(
        (function) => function.name == symbols[module.allocate!],
      );
      final callers = _callers(lowered, allocate, hooks);
      String chain(LirFunction function) => [
        for (LirFunction? at = function; at != null; at = callers[at]) at.name,
      ].join(' < ');
      bool allocates(LirInstruction instruction) => switch (instruction) {
        Alloc() || CallIndirect() => true,
        Call(:final symbol) => symbol == allocate.name,
        _ => false,
      };
      final found = [
        for (final function in callers.keys)
          for (final block in function.blocks)
            for (final instruction in [
              ...block.instructions,
              if (block.terminator case Invoke(:final call)) call,
            ])
              if (allocates(instruction)) '${chain(function)}: $instruction',
      ];
      expect(found, isEmpty);
    },
  );
}
