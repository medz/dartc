import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart' show parseArgument;
import 'package:dartc_ir/verify.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('argument parsing borrows bytes without calls or owned storage', () {
    final parser = parseCommandInteger();
    verifyLir(parser, {parseArgument: 2});
    final [source, result] = parser.parameters;
    final ops = parser.blocks.expand((b) => b.definitions.map((d) => d.$2));
    expect(
      ops.any((o) => o is CallDirect || o is CallAddress || o is StackSpace),
      isFalse,
    );
    expect(ops.whereType<LoadWord>().first.address, source);
    expect(ops.whereType<StoreWord>().single.address, result);
  });
}
