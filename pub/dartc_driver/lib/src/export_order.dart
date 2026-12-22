part of '../dartc_driver.dart';

const _waitToPublish = (library: 'dartc', name: 'waitToPublish');

/// A total call tree doing only integer arithmetic and record projections
/// has a single visible effect, returning the C result. It can compute the
/// word before taking its place in the order of exports. Require a bounded
/// stack even for a recursive callee. A foreign read, a binding or the
/// floating-point environment would make early evaluation observable.
Set<Declaration> _wordResults(
  Map<Declaration, MirFunction> bodies,
  Map<Declaration, ForeignPrototype> abis,
  Set<Declaration> independent,
) {
  bool local(MirOp op) => switch (op) {
    IntLiteral() ||
    NullLiteral() ||
    IsNull() ||
    IntAdd() ||
    IntSubtract() ||
    IntMultiply() ||
    IntAnd() ||
    IntShiftLeft() ||
    IntModulo() ||
    IntLess() ||
    WordEquals() ||
    ConstructRecord() ||
    ProjectRecord() ||
    StaticCall() => true,
    _ => false,
  };
  bool word(ForeignValue v) => switch (v.storage.format) {
    .signed || .unsigned => true,
    _ => false,
  };
  final expressions = bodies.values.where(
    (body) =>
        independent.contains(body.declaration) &&
        body.blocks.every((b) => b.definitions.every((d) => local(d.$2))),
  );
  final ordered = _integerReturns(
    expressions,
    frame: _IntegerFrames(bodies).at,
  );
  return {
    for (final MapEntry(:key, :value) in abis.entries)
      if (ordered.boundedStack.contains(key) &&
          word(value.result) &&
          value.arguments.every(word))
        key,
  };
}

/// Insert the check only at the C boundary, after ABI result conversion.
/// An internal call, even to another export, must not wait on its owner.
LirFunction _publishResult(LirFunction f) {
  final check = BlockId(f.blockLimit);
  final done = BlockId(check.index + 1), wait = BlockId(check.index + 2);
  final word = ValueId(f.valueLimit), gate = ValueId(word.index + 1);
  final busy = ValueId(word.index + 2), ready = ValueId(word.index + 3);
  return f.withBlocks([
    for (final b in f.blocks)
      if (b.end case Return(:final value, rest: []))
        BasicBlock(
          b.id,
          b.parameters,
          b.definitions,
          Jump(Edge(check, [value])),
          cold: b.cold,
        )
      else
        b,
    BasicBlock(
      check,
      [word],
      [(gate, DataAddress(exportMutex)), (busy, LoadAcquire32(gate))],
      Branch(busy, Edge(wait), Edge(done)),
    ),
    BasicBlock(done, [], [], Return(word)),
    BasicBlock(
      wait,
      [],
      [
        (ready, CallDirect(_waitToPublish, [word])),
      ],
      Return(ready),
      cold: true,
    ),
  ]);
}

/// Contention includes an active nonreturning call or a completed heap
/// release. Use the existing lock's wait queue, including its wake chain.
/// The lock was busy, so a word lock is taken as a contender, and its
/// release wakes the next one.
Fragment _waitForOrder(Target target, {required bool wordLock}) {
  final f = WordBuilder(_waitToPublish), b = f.block(1);
  final mutex = b.add(DataAddress(exportMutex));
  b.add(CallDirect(wordLock ? linuxContend : exportLock, [mutex]));
  b.add(CallDirect(wordLock ? linuxWakeContender : exportUnlock, [mutex]));
  b.end = Return(b.parameters.single);
  final body = f.finish();
  assert(() {
    verifyLir(body, {
      exportLock: 1,
      exportUnlock: 1,
      linuxContend: 1,
      linuxWakeContender: 1,
    });
    return true;
  }());
  return emitNativeFunction(
    target,
    body,
    _serviceSymbol(_waitToPublish),
    _serviceSymbol,
    hostLinked: true,
  );
}
