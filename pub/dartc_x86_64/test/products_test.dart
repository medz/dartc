import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

/// The fused code for a product of two of three arguments and the other one.
List<int> _code(ProductMode mode, List<int> order) {
  const id = Declaration(library: 'test', name: 'product');
  final f = WordBuilder(id), b = f.block(3);
  final [x, y, term] = [for (final i in order) b.parameters[i]];
  b.end = Return(b.add(ProductF64(mode, x, y, term)));
  final body = f.finish(
    signature: const CallSignature(doubles: {0, 1, 2}, returnsDouble: true),
  );
  return compileFunction(body, id.name, (d) => d.name, fused: true).code;
}

void main() {
  test('a fused product overwrites the operand that is the result', () {
    // VFMADD231SD, VFMADD213SD and VFMSUB231SD XMM0,XMM1,XMM2.
    expect(_code(.accumulate, [1, 2, 0]), [0xc4, 0xe2, 0xf1, 0xb9, 0xc2, 0xc3]);
    expect(_code(.accumulate, [0, 1, 2]), [0xc4, 0xe2, 0xf1, 0xa9, 0xc2, 0xc3]);
    expect(_code(.residual, [2, 1, 0]), [0xc4, 0xe2, 0xe9, 0xbb, 0xc1, 0xc3]);
  });

  test('three words and a spilled result need the stack once more', () {
    const id = Declaration(library: 'test', name: 'products');
    final f = WordBuilder(id), b = f.block(3);
    final [x, y, term] = b.parameters;
    final products = [
      for (var i = 0; i < 16; i++) b.add(ProductF64(.accumulate, x, y, term)),
    ];
    final sum = products.reduce((a, p) => b.add(BinaryF64(.add, a, p)));
    b.end = Return(sum);
    final body = f.finish(signature: const CallSignature(returnsDouble: true));
    final code = compileFunction(body, id.name, (d) => d.name, fused: true);
    // PUSH RSI, VFMADD231SD XMM15,XMM14,[RSP] and LEA RSP,[RSP+8].
    final text = String.fromCharCodes(code.code);
    expect(
      text,
      contains(
        String.fromCharCodes(const [
          ...[0x56, 0xc4, 0x62, 0x89, 0xb9, 0x3c, 0x24],
          ...[0x48, 0x8d, 0x64, 0x24, 8],
        ]),
      ),
    );
  });
}
