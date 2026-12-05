import 'package:dartc_compiler/lir.dart';
import 'package:test/test.dart';

enum _Between() {
  nothing,
  store,
  call,
  allocate,
}

void main() {
  test('a repeated load is valid only for the same available memory', () {
    for (final between in _Between.values) {
      for (final private in [false, true]) {
        for (final fold in [false, true]) {
          final entry = LirBlock(), middle = LirBlock(), exit = LirBlock();
          final bad = LirBlock()..end(Unreachable());
          final address = entry.add(SymbolAddress('cell'));
          final first = entry.add(Load(.i64, address));
          final bit = entry.add(ConstInt(1));
          entry.end(
            Branch(
              entry.add(IntBinary(.xor, bit, bit)),
              LirEdge(bad),
              LirEdge(middle),
            ),
          );
          final before = middle.add(SymbolAddress('cell'));
          final signature = LirSignature([.ptr]);
          switch (between) {
            case .nothing:
              break;
            case .store:
              middle.add(Store(.i64, before, middle.add(ConstInt(42))));
            case .call:
              middle.add(Call('change', signature, [before]));
            case .allocate:
              middle.add(Alloc(middle.add(ConstInt(32))));
          }
          middle.end(Jump(LirEdge(exit)));
          final last = exit.add(Load(.i64, exit.add(SymbolAddress('cell'))));
          exit.end(Return(exit.add(IntBinary(.sub, last, first))));
          final f = LirFunction('f', LirSignature([], .i64), [
            entry,
            middle,
            exit,
            bad,
          ]);
          final body = fold ? foldFunction(f, {if (private) 'cell'}) : f;
          final module = LirModule(
            functions: [body],
            data: [
              LirData(
                'cell',
                [5, 0, 0, 0, 0, 0, 0, 0],
                writable: true,
                isolated: private,
              ),
            ],
            externals: [LirExternal('change', signature)],
          );
          verifyModule(module);
          final result = LirInterpreter(
            module,
            externals: {
              'change': (memory, args) {
                memory.store(.i64, args.single, 0, 17);
                return null;
              },
            },
          ).call('f', []);
          expect(result, switch (between) {
            .call => 12,
            .store => 37,
            _ => 0,
          });
          if (!fold) continue;
          expect(body.blocks.contains(bad), isFalse);
          expect(
            body.blocks.expand((b) => b.instructions).whereType<Load>(),
            hasLength(private && between == .nothing ? 1 : 2),
          );
        }
      }
    }
  });

  test('constant parts of addresses go into loads and stores', () {
    final block = LirBlock([.ptr, .i64]);
    final [pointer, number] = block.parameters;
    final field = block.add(PtrAdd(pointer, block.add(ConstInt(16))));
    final first = block.add(Load(.i64, field, offset: 8));
    final sum = block.add(IntBinary(.add, number, block.add(ConstInt(24))));
    final second = block.add(Load(.i64, block.add(Convert(.intToPtr, sum))));
    block.add(Store(.i64, field, first));
    block.end(Return(block.add(IntBinary(.add, first, second))));
    final f = LirFunction('f', LirSignature([.ptr, .i64], .i64), [block]);
    final folded = foldFunction(f, const {});
    final instructions = folded.blocks.single.instructions;
    expect(
      [
        for (final access in instructions)
          if (access case Load(:final offset) || Store(:final offset)) offset,
      ],
      [24, 24, 16],
    );
    expect(
      [
        for (final access in instructions)
          if (access case Load(:final base) || Store(:final base))
            switch (base) {
              PtrAdd() || Convert(operand: IntBinary()) => true,
              _ => false,
            },
      ],
      [false, false, false],
    );
  });

  test('stores to objects keep what was read of symbols', () {
    final block = LirBlock([.ref, .ptr]);
    final [object, raw] = block.parameters;
    LirValue read() => block.add(Load(.i64, block.add(StaticObject('cell'))));
    final first = read();
    block.add(Store(.i64, object, first, offset: 8));
    final second = read();
    block.add(Store(.i64, block.add(StaticObject('other')), second));
    final third = read();
    block.add(Store(.i64, raw, third));
    final fourth = read();
    block.end(Return(block.add(IntBinary(.add, third, fourth))));
    final f = LirFunction('f', LirSignature([.ref, .ptr], .i64), [block]);
    final folded = foldFunction(f, const {'cell', 'other'});
    final loads = folded.blocks.single.instructions.whereType<Load>();
    expect(loads, hasLength(2));
  });

  test('constants of the same operation in a row are one', () {
    final block = LirBlock([.i64]);
    final once = block.add(
      IntBinary(.or, block.parameters.single, block.add(ConstInt(2))),
    );
    block.end(Return(block.add(IntBinary(.or, once, block.add(ConstInt(8))))));
    final f = LirFunction('f', LirSignature([.i64], .i64), [block]);
    final end = foldFunction(f, const {}).blocks.single.terminator! as Return;
    expect(end.value, isA<IntBinary>());
    final IntBinary(:left, :right) = end.value! as IntBinary;
    expect(left, f.entry.parameters.single);
    expect((right as ConstInt).value, 10);
  });

  test('comparisons that ranges decide are constants', () {
    final entry = LirBlock([.i64]), join = LirBlock([.i64]);
    final x = entry.parameters.single;
    final low = entry.add(IntBinary(.and, x, entry.add(ConstInt(3))));
    entry.end(
      Branch(x, LirEdge(join, [low]), LirEdge(join, [entry.add(ConstInt(8))])),
    );
    final value = join.parameters.single;
    final negative = join.add(Compare(.lt, value, join.add(ConstInt(0))));
    final small = join.add(Compare(.ult, value, join.add(ConstInt(9))));
    join.end(Return(join.add(IntBinary(.sub, small, negative))));
    final f = LirFunction('f', LirSignature([.i64], .i64), [entry, join]);
    final end = foldFunction(f, const {}).blocks.last.terminator! as Return;
    expect((end.value! as ConstInt).value, 1);
  });

  test('signed division by two uses a shift when the low bit is zero', () {
    final entry = LirBlock([.i64, .i64]);
    final [x, y] = entry.parameters;
    LirValue number(int n) => entry.add(ConstInt(n));
    LirValue op(IntOp op, LirValue a, LirValue b) =>
        entry.add(IntBinary(op, a, b));
    final two = number(2), three = number(3);
    final sum = op(.add, x, y), flipped = op(.xor, sum, three);
    final examples = [
      (op(.and, x, number(-2)), two, IntOp.sar),
      (op(.shl, x, three), two, IntOp.sar),
      (op(.add, sum, sum), two, IntOp.sar),
      (op(.mul, sum, op(.sub, sum, three)), two, IntOp.sar),
      (op(.and, flipped, sum), two, IntOp.sar),
      (op(.xor, op(.or, flipped, sum), three), two, IntOp.sar),
      (op(.mul, x, op(.add, y, three)), two, IntOp.div),
      (op(.or, x, three), two, IntOp.div),
      (op(.shl, x, number(0)), two, IntOp.div),
      (op(.mul, x, two), three, IntOp.div),
      (x, two, IntOp.div),
    ];
    final quotients = [
      for (final (value, divisor, _) in examples) op(.div, value, divisor),
    ];
    entry.end(Return(quotients.reduce((a, b) => op(.xor, a, b))));
    final f = LirFunction('f', LirSignature([.i64, .i64], .i64), [entry]);
    final module = LirModule(functions: [f]);
    final inputs = [
      [-3, 0],
      [0xffffffff, 0],
      [0x7fffffffffffffff, 1],
      [-0x8000000000000000, -1],
      [16, -7],
    ];
    final original = LirInterpreter(module);
    final expected = [for (final args in inputs) original.call('f', args)];
    final folded = LirModule(functions: [foldFunction(f, const {})]);
    verifyModule(folded);
    expect(
      [
        for (final i in entry.instructions.whereType<IntBinary>())
          if (i.op == .sar || i.op == .div) (i.op, (i.right as ConstInt).value),
      ],
      [
        for (final (_, divisor, op) in examples)
          (op, op == .sar ? 1 : (divisor as ConstInt).value),
      ],
    );
    final interpreter = LirInterpreter(folded);
    expect([for (final args in inputs) interpreter.call('f', args)], expected);
  });
}
