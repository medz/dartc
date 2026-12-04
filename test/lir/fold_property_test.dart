import 'package:dartc_compiler/lir.dart';
import 'package:test/test.dart';

import '../emit/random_lir.dart';
import '../image/agree.dart';
import '../image/unwind.dart';

/// What [interpreter] gives for [function] of [arguments], or what it throws.
Object? _outcome(
  LirInterpreter interpreter,
  String function,
  List<Object> arguments,
) {
  try {
    return interpreter.call(function, arguments);
  } on LirFault catch (fault) {
    return '$fault';
  } on Object catch (thrown) {
    return thrown.runtimeType;
  }
}

LirInterpreter _interpreter(List<LirFunction> functions) => LirInterpreter(
  LirModule(
    functions: [throwFunction, ...functions, allocateFunction],
    externals: [callocExternal],
  ),
);

void main() {
  test('folding never changes what random functions compute', () {
    var compared = 0;
    for (var seed = 0; seed < 200; seed++) {
      final random = RandomLir(seed);
      final functions = random.functions();
      // Folding changes blocks in place, so it folds another copy.
      final folded = [
        for (final f in RandomLir(seed).functions()) foldFunction(f, const {}),
      ];
      final before = _interpreter(functions), after = _interpreter(folded);
      for (final made in functions) {
        final LirSignature(:parameters, :result) = made.signature;
        // Objects are new each time, so only numbers compare.
        if (parameters.contains(LirType.ref) || result == .ref) continue;
        for (var i = 0; i < 4; i++) {
          final arguments = [...made.signature.parameters.map(random.argument)];
          final expected = _outcome(before, made.name, arguments);
          final actual = _outcome(after, made.name, arguments);
          // Doubles compare by their bits, so that NaN equals itself.
          expect(
            actual is double ? actual.toString() : actual,
            expected is double ? expected.toString() : expected,
            reason: '${made.name}$arguments',
          );
          compared++;
        }
      }
    }
    expect(compared, greaterThan(1000));
  });
}
