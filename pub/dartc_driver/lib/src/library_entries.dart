part of '../dartc_driver.dart';

/// The entry of a function that shares nothing with others that run.
CEntry _unordered(
  ForeignPrototype prototype, [
  EntryIsolate isolate = .current,
]) => (
  prototype: prototype,
  mutex: null,
  wordLock: false,
  reentrantHeap: false,
  rewinds: false,
  isolate: isolate,
  isOfLibrary: false,
  reaps: false,
);

/// How C enters a library: by its exports and by the callbacks that it gets.
extension on ObjectPlan {
  /// The callbacks among [bodies] that take turns with the exports, and how C
  /// enters the others, which run on any thread at any time.
  ({Map<Declaration, ForeignPrototype> turns, Map<Declaration, CEntry> threads})
  _callbacks(Map<Declaration, MirFunction> bodies) {
    final turns = <Declaration, ForeignPrototype>{};
    final threads = <Declaration, CEntry>{};
    for (final MapEntry(:key, :value) in _front.entries.entries) {
      if (!bodies.containsKey(key)) continue;
      value.heapless != null
          ? threads[key] = _unordered(value.prototype)
          : turns[key] = value.prototype;
    }
    return (turns: turns, threads: threads);
  }

  /// Has each callback that takes a turn end as an export does.
  void _settleCallbacks() {
    if (_front.eventLoop == null) return;
    for (final MapEntry(key: id, :value) in _front.entries.entries) {
      final body = _functions[id];
      if (value.heapless != null || body == null) continue;
      final inner = Declaration(library: id.library, name: '${id.name}.body');
      _functions[inner] = MirFunction(
        inner,
        body.blocks,
        signature: body.signature,
      );
      _nameBody(inner);
      _code._signatures?[inner] = body.parameters.length;
      _settling(inner, id);
    }
  }

  /// Makes [id] what C enters for [body], and gives it. The work that it
  /// schedules runs before C continues, but not when code of the library calls
  /// it. That code can also wait for C, and its work comes after it.
  Declaration _settling(Declaration body, Declaration id) {
    final loop = _front.eventLoop;
    if (loop == null) return body;
    final signature = _functions[body]!.signature;
    final count = _functions[body]!.parameters.length;
    final parameters = List.generate(count, ValueId.new);
    ValueId value(int n) => ValueId(count + n);
    final run = StaticCall(
      loop,
      const [],
      signature: _functions[loop]!.signature,
    );
    const settle = BlockId(1), end = BlockId(2);
    _functions[id] = MirFunction(id, [
      BasicBlock(const BlockId(0), parameters, [
        (value(0), StaticCall(body, parameters, signature: signature)),
        (value(1), ForeignSlot(suspendedFrames)),
        (
          value(2),
          ForeignRead(value(1), 0, const ForeignStorage(.unsigned, 8)),
        ),
        (value(3), IntLiteral(0)),
        (value(4), WordEquals(value(2), value(3))),
      ], Branch(value(4), Edge(settle), Edge(end))),
      BasicBlock(settle, const [], [(value(5), run)], Jump(Edge(end))),
      BasicBlock(end, const [], const [], Return(value(0))),
    ], signature: signature);
    _nameBody(id);
    _code._signatures?[id] = count;
    return id;
  }
}
