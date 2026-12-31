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
    final body = MirFunction(Declaration(library: 'test', name: 'operator'), [
      BasicBlock(b(0), [v(0), v(1)], [(v(2), op)], Return(v(2))),
    ]);
    final f = body.lower(
      entry: (
        prototype: ForeignPrototype(inputs, word(.signed, bytes), 0),
        mutex: null,
        wordLock: false,
        rewinds: false,
        isOfLibrary: false,
        reaps: false,
        isolate: .current,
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

LirFunction _picked(CEntry entry) {
  const b = BlockId.new, v = ValueId.new;
  return MirFunction(Declaration(library: 'test', name: 'pick'), [
    BasicBlock(b(0), [v(0)], [], Branch(v(0), Edge(b(1)), Edge(b(2)))),
    BasicBlock(b(1), [], [], Return(v(0))),
    BasicBlock(b(2), [], [(v(1), IntLiteral(7))], Return(v(1))),
  ]).lower(entry: entry);
}

CEntry _entry(bool rewinds, {bool wordLock = false}) => (
  prototype: null,
  mutex: 'mutex',
  wordLock: wordLock,
  rewinds: rewinds,
  isOfLibrary: false,
  reaps: false,
  isolate: .current,
  reentrantHeap: false,
);

void main() {
  test('an integer entry can ignore only unobserved high bits', _lowResult);

  test('a C entry locks first and unlocks and rewinds at every return', () {
    final f = _picked(_entry(true));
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
    final locked = _picked(_entry(false));
    expect(
      locked.blocks.expand((block) => block.definitions).map((d) => d.$2),
      everyElement(isNot(isA<LoadWord>())),
    );
  });

  test('a word lock calls only for a holder or a contender', () {
    // A word lock is taken and released in line at every return. Only
    // waiting for a holder and waking a contender call out, each on the
    // branch taken when the atomic access finds the word busy or contended.
    final word = _picked(_entry(true, wordLock: true));
    final ops = [
      for (final block in word.blocks) ...block.definitions.map((d) => d.$2),
    ];
    expect(ops.whereType<TryLock32>(), hasLength(1));
    expect(ops.whereType<ReleaseLock32>(), hasLength(2));
    final atomic = {
      for (final block in word.blocks)
        for (final (id, op) in block.definitions)
          if (op is TryLock32 || op is ReleaseLock32) id,
    };
    final calls = [
      for (final block in word.blocks)
        if (block.end case Branch(:final condition, :final yes)
            when atomic.contains(condition))
          for (final (_, op)
              in word.blocks.firstWhere((b) => b.id == yes.block).definitions)
            (op as CallDirect).target,
    ];
    expect(calls, [linuxContend, linuxWakeContender, linuxWakeContender]);
    expect(ops.whereType<CallDirect>(), hasLength(3));
    // Heap state is read only after the lock is held.
    final take = ops.indexWhere((op) => op is TryLock32);
    expect(ops.indexWhere((op) => op is LoadWord), greaterThan(take));
  });
}
