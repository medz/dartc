import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:test/test.dart';

void main() {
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

    final f = lowered((prototype: null, mutex: 'mutex', rewinds: true));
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
    final locked = lowered((prototype: null, mutex: 'mutex', rewinds: false));
    expect(
      locked.blocks.expand((block) => block.definitions).map((d) => d.$2),
      everyElement(isNot(isA<LoadWord>())),
    );
  });

  test('a native name and the same Dart text have distinct bases', () {
    String symbol(MirOp source) {
      const v = ValueId.new;
      final body = MirFunction(
        (library: 'test', name: 'address'),
        [
          BasicBlock(BlockId(0), [], [(v(0), source)], Return(v(0))),
        ],
      ).lower(literal: (s) => s.cString ? 'bytes-${s.text}' : 'text-${s.text}');
      final (_, op) = body.blocks.single.definitions.single;
      return (op as DataAddress).symbol;
    }

    expect(symbol(ForeignName('é')), 'bytes-é');
    expect(symbol(StringLiteral('é')), 'text-é');
    expect(symbol(StringLiteral('é\x00')), 'text-é\x00');
  });
}
