import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:test/test.dart';

/// The lanes of one element lie next to each other.
void main() {
  test('elements a number apart share an address until a call', () {
    const v = ValueId.new;
    const other = Declaration(library: 'test', name: 'other');
    for (final (calls, addresses) in [(false, 1), (true, 2)]) {
      final body = MirFunction(Declaration(library: 'test', name: 'pair'), [
        BasicBlock(
          const BlockId(0),
          [v(0), v(1)],
          [
            (v(2), ReadElement(v(0), v(1), reference: false)),
            if (calls) (v(3), StaticCall(other, const [])),
            (v(4), IntLiteral(1)),
            (v(5), IntAdd(v(1), v(4))),
            (v(6), ReadElement(v(0), v(5), reference: false)),
            (v(7), IntAdd(v(2), v(6))),
          ],
          Return(v(7)),
        ),
      ], signature: const CallSignature(references: {0})).lower();
      final ops = body.blocks.expand((b) => b.definitions).map((d) => d.$2);
      expect(ops.whereType<SubProductI64>(), hasLength(addresses));
      expect(ops.whereType<LoadWord>().map((o) => o.offset).toSet(), {24, 32});
    }
  });

  test('accesses far from an address and near each other share one', _far);

  test('the start of an element of two words is one scaled address', () {
    const v = ValueId.new;
    for (final (number, twice) in [
      (2, IntMultiply(v(1), v(2))),
      (1, IntShiftLeft(v(1), v(2))),
    ]) {
      final body = MirFunction(Declaration(library: 'test', name: 'first'), [
        BasicBlock(
          const BlockId(0),
          [v(0), v(1)],
          [
            (v(2), IntLiteral(number)),
            (v(3), twice),
            (v(4), ReadElement(v(0), v(3), reference: false)),
          ],
          Return(v(4)),
        ),
      ], signature: const CallSignature(references: {0})).lower();
      final definitions = body.blocks.expand((b) => b.definitions).toList();
      final sum = definitions
          .map((d) => d.$2)
          .whereType<SubProductI64>()
          .single;
      expect(sum.left, v(1));
      expect(
        definitions.where((d) => d.$1 == sum.right).single.$2,
        isA<ConstI64>().having((c) => c.bits, 'bits', -16),
      );
    }
  });

  test('the compiler counts the bytes of a known length', _bytes);
  test('numbers in tables behind each other share one scaled address', _tables);
  test('a short array and the objects next to it take one test', _together);
}

void _together() {
  const v = ValueId.new;
  const list = Declaration(library: 'test', name: 'list');
  const other = Declaration(library: 'test', name: 'other');
  // Where the program calls something else anyway, a call makes objects too,
  // but not where the function may come again and again.
  for (final (between, tests, shared) in const [
    (null, 1, 2),
    (other, 0, 1),
    (list, 2, 1),
  ]) {
    final body = MirFunction(
      list,
      [
        BasicBlock(
          const BlockId(0),
          [v(0)],
          [
            (v(1), IntLiteral(2)),
            (v(2), NewInstance(5, 1, storage: .heap)),
            (v(3), WriteField(v(2), 0, v(1), reference: false)),
            (v(4), NewArray(7, v(1), reference: true, cleared: false)),
            (v(5), IntLiteral(0)),
            (v(6), WriteElement(v(4), v(5), v(0), reference: true)),
            (v(7), IntLiteral(1)),
            (v(8), WriteElement(v(4), v(7), v(2), reference: true)),
            if (between != null) (v(9), StaticCall(between, const [])),
            (v(10), NewInstance(6, 2, storage: .heap)),
            (v(11), WriteField(v(10), 0, v(4), reference: true)),
            (v(12), WriteField(v(10), 1, v(1), reference: false)),
          ],
          Return(v(10)),
        ),
      ],
      signature: const CallSignature(references: {0}, returnsReference: true),
    ).lower();
    final ops = [
      for (final b in body.blocks) ...b.definitions.map((d) => d.$2),
    ];
    expect(
      ops.whereType<LoadWord>().where((o) => o.offset == youngLimit),
      hasLength(tests),
    );
    // The collector knows nothing yet of what was made after it last ran.
    expect(ops.whereType<CallDirect>().map((c) => c.target).toSet(), {
      allocateObject,
      ?between,
    });
    expect(ops.whereType<ObjectAddress>(), hasLength(shared));
  }
}

void _bytes() {
  const v = ValueId.new;
  for (final (known, choices) in [(true, 0), (false, 1)]) {
    final body = MirFunction(Declaration(library: 'test', name: 'array'), [
      BasicBlock(
        const BlockId(0),
        [v(0)],
        [
          (v(1), IntLiteral(3)),
          (v(2), NewArray(7, known ? v(1) : v(0), reference: false)),
        ],
        Return(v(2)),
      ),
    ], signature: const CallSignature(returnsReference: true)).lower();
    final definitions = {
      for (final block in body.blocks) ...{
        for (final (id, op) in block.definitions) id: op,
      },
    };
    expect(definitions.values.whereType<SelectI64>(), hasLength(choices));
    final call = definitions.values.whereType<CallDirect>().single;
    final size = definitions[call.arguments.first];
    if (known) expect((size! as ConstI64).bits, 24);
  }
}

void _tables() {
  const v = ValueId.new;
  final body = MirFunction(Declaration(library: 'test', name: 'tables'), [
    BasicBlock(
      const BlockId(0),
      [v(0), v(1), v(2)],
      [
        (v(3), IntLiteral(4)),
        (v(4), IntMultiply(v(2), v(3))),
        (v(5), IntLiteral(4096)),
        (v(6), IntAdd(v(5), v(4))),
        (v(7), IntLiteral(4096 * 4)),
        (v(8), IntAdd(v(7), v(4))),
        for (final (i, index) in [4, 6, 8].indexed)
          (v(9 + i), ReadSpan(v(0), v(1), v(index), bytes: 4)),
        (v(12), IntAdd(v(9), v(10))),
        (v(13), IntAdd(v(11), v(12))),
      ],
      Return(v(13)),
    ),
  ], signature: const CallSignature(references: {0})).lower();
  final ops = [for (final b in body.blocks) ...b.definitions.map((d) => d.$2)];
  // No target reaches the third in one instruction.
  expect(ops.whereType<SubProductI64>().map((o) => (o.from, o.left)), [
    (v(1), v(2)),
  ]);
  expect(ops.whereType<LoadWord>().map((o) => o.offset), [0, 4096, 0]);
}

void _far() {
  const v = ValueId.new, far = 1 << 20;
  final body = MirFunction(Declaration(library: 'test', name: 'far'), [
    BasicBlock(
      const BlockId(0),
      [v(0)],
      [
        (v(1), NullLiteral()),
        (v(2), IntLiteral(0)),
        for (final (i, at) in [far, far + 8, far - 8].indexed) ...[
          (v(3 * i + 3), IntLiteral(at)),
          (v(3 * i + 4), IntAdd(v(0), v(3 * i + 3))),
          (
            v(3 * i + 5),
            WriteSpan(v(1), v(3 * i + 4), v(2), v(0), scale: 1, bytes: 8),
          ),
        ],
      ],
      Return(v(2)),
    ),
  ]).lower();
  final stores = body.blocks
      .expand((b) => b.definitions)
      .map((d) => d.$2)
      .whereType<StoreWord>();
  expect(stores.map((s) => s.offset), [0, 8, -8]);
  expect({for (final s in stores) s.address}, hasLength(1));
}
