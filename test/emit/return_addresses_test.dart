import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/native.dart' show Target;
import 'package:test/test.dart';

import '../image/agree.dart';
import '../image/unwind.dart';
import 'random_lir.dart';

/// Checks that each call returns to the function it is in: stack maps,
/// handlers and source places find frames by the address a call returns to,
/// and calls that never return may end their block without a trap.
void _expectInside(EmittedCode code) {
  final starts = code.functions.values.toSet().toList()..sort();
  int endOf(int offset) => starts.firstWhere(
    (start) => start > offset,
    orElse: () => code.text.length,
  );
  final returns = [
    for (final map in code.stackMaps) map.returnOffset,
    for (final target in code.throwTargets) target.returnOffset,
  ];
  expect(returns, isNotEmpty);
  for (final at in returns) {
    // The call itself is just before where it returns to.
    expect(at, lessThan(endOf(at - 1)), reason: 'return to $at');
  }
}

void main() {
  for (final target in [Target.macosArm64, Target.linuxX64]) {
    test('calls return inside their functions on $target', () {
      for (var seed = 0; seed < 60; seed++) {
        final functions = RandomLir(seed).functions().toList();
        final module = program(
          [throwFunction, ...functions],
          const [],
          const [],
        );
        _expectInside(emitCode(module, target: target));
      }
    });
  }
}
