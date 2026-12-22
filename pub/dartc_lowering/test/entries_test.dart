import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:test/test.dart';

void _lowResult() {
  const b = BlockId.new, v = ValueId.new;
  ForeignValue word(ForeignFormat format, int bytes) => ForeignValue(
    ForeignStorage(format, bytes),
    [false],
    stride: 8,
    stack: null,
    indirect: false,
  );
  final inputs = [word(.signed, 4), word(.unsigned, 4)];
  List<WordOp> lowered(MirOp op, int bytes) {
    final body = MirFunction(
      (library: 'test', name: 'operator'),
      [
        BasicBlock(b(0), [v(0), v(1)], [(v(2), op)], Return(v(2))),
      ],
    );
    final f = body.lower(
      entry: (
        prototype: ForeignPrototype(inputs, word(.signed, bytes), 0),
        mutex: null,
        rewinds: false,
        entersIsolate: false,
        reentrantHeap: false,
      ),
    );
    return [for (final (_, op) in f.blocks.first.definitions) op];
  }

  final add = IntAdd(v(0), v(1));
  expect(lowered(add, 4), [isA<AddI64>()]);
  final extensions = [isA<SignExtendI32>(), isA<ZeroExtendI32>()];
  expect(lowered(add, 8), [...extensions, isA<AddI64>()]);
  // For a count of 1 the shift may not see 2^32 + 1 and discard x.
  expect(lowered(IntShiftLeft(v(0), v(1)), 4).take(2), extensions);
}

void main() {
  test('an integer entry can ignore only unobserved high bits', _lowResult);

  test('a C entry locks first and unlocks and rewinds at every return', () {
    const b = BlockId.new, v = ValueId.new;
    LirFunction lowered(CEntry entry) => MirFunction(
      (library: 'test', name: 'pick'),
      [
        BasicBlock(b(0), [v(0)], [], Branch(v(0), Edge(b(1)), Edge(b(2)))),
        BasicBlock(b(1), [], [], Return(v(0))),
        BasicBlock(b(2), [], [(v(1), IntLiteral(7))], Return(v(1))),
      ],
    ).lower(entry: entry);

    CEntry entry(bool rewinds) => (
      prototype: null,
      mutex: 'mutex',
      rewinds: rewinds,
      entersIsolate: false,
      reentrantHeap: false,
    );
    final f = lowered(entry(true));
    final [(_, address), (_, lock), ...] = f.blocks.first.definitions;
    expect(
      address,
      isA<DataAddress>().having((d) => d.symbol, 'symbol', 'mutex'),
    );
    expect(
      lock,
      isA<CallDirect>().having((c) => c.target, 'target', exportLock),
    );
    final symbols = {
      for (final block in f.blocks)
        for (final (id, op) in block.definitions)
          if (op is DataAddress) id: op.symbol,
    };
    final exits = f.blocks.where((block) => block.end is Return).toList();
    expect(exits, hasLength(2));
    for (final exit in exits) {
      final last = exit.definitions.last.$2;
      expect(
        last,
        isA<CallDirect>().having((c) => c.target, 'target', exportUnlock),
      );
      expect(symbols[(last as CallDirect).arguments.single], 'mutex');
    }
    final rewinds = [
      for (final block in f.blocks)
        for (final (_, op) in block.definitions)
          if (op is StoreWord && op.offset == youngCursor) block.id,
    ];
    expect(rewinds, hasLength(2));

    // An entry that only locks reads no heap state.
    final locked = lowered(entry(false));
    expect(
      locked.blocks.expand((block) => block.definitions).map((d) => d.$2),
      everyElement(isNot(isA<LoadWord>())),
    );
  });
}
