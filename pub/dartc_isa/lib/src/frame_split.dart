part of '../allocation.dart';

/// Emits [function] as the code of [symbol], by [emit] of a function and the
/// block that comes last in it. What the function does before it needs a
/// frame, where some path ends there, becomes a part of its own without one.
/// Each part is allocated for itself, so a value that a call interrupts moves
/// to a preserved register only on the way to the call.
Fragment emitSplit(
  LirFunction function,
  RegisterFile file,
  String symbol,
  String Function(Declaration) symbolOf,
  Fragment Function(
    LirFunction function,
    String symbol,
    String Function(Declaration) symbolOf,
    BlockId? last,
  )
  emit,
) {
  final ended = _lastCalls(function);
  final framed = {
    for (final b in ended.blocks)
      if (_needsFrame(b, file)) b.id,
  };
  if (framed.isEmpty) return emit(ended, symbol, symbolOf, null);
  final split = _split(ended, function, file, framed);
  if (split == null) return emit(function, symbol, symbolOf, null);
  final (:first, :last, :rest) = split;
  final name = '$symbol.rest';
  return emit(
    first,
    symbol,
    (id) => id == rest.declaration ? name : symbolOf(id),
    last,
  ).followedBy(emit(rest, name, symbolOf, null));
}

/// A function in two parts. `first` needs no frame and ends, in its block
/// `last`, in a tail call of `rest`, whose code follows it.
typedef _Parts = ({LirFunction first, BlockId last, LirFunction rest});

_Parts? _split(
  LirFunction function,
  LirFunction whole,
  RegisterFile file,
  Set<BlockId> framed,
) {
  if (framed.contains(function.blocks.first.id)) return null;
  final split = _FrameSplit(function, whole, file, framed);
  final start = split.start();
  if (start == null) return null;
  final parts = split.divide(start);
  if (parts == null || RegisterAllocation(parts.first, file).needsFrame) {
    return null;
  }
  return parts;
}

bool _needsFrame(BasicBlock<WordOp> block, RegisterFile file) {
  // What follows a call needs the frame, also where that returns its value.
  final last = block.definitions.where((d) => d.$2 is! ResultLane).lastOrNull;
  final tail = switch (block.end) {
    Return(value: final call) ||
    Stop(:final call, frame: != .kept) when call == last?.$1 => call,
    _ => null,
  };
  return block.definitions.any(
    (d) => switch (d.$2) {
      CallOp() when !file.links(d.$2) => false,
      final CallOp call when _canEnd(call) => d.$1 != tail,
      CallOp() || StackSpace() || StackArguments() || FrameAddress() => true,
      _ => false,
    },
  );
}

final class _FrameSplit(
  final LirFunction _function,
  final LirFunction _whole,
  final RegisterFile _file,
  final Set<BlockId> _framed,
) {
  late final _blocks = _function.blockTable;
  late final _tree = _function.dominators;

  Set<BlockId> _reached(BlockId from, {BlockId? without, LirFunction? within}) {
    final blocks = within?.blockTable ?? _blocks;
    final reached = {from}, pending = [from];
    while (pending.isNotEmpty) {
      for (final e in blocks[pending.removeLast()]!.end.edges) {
        if (e.block != without && reached.add(e.block)) pending.add(e.block);
      }
    }
    return reached;
  }

  /// A block that only returns, which both parts can have.
  bool _returns(BlockId id) {
    final b = _blocks[id]!;
    return b.end is Return && b.definitions.every((d) => d.$2 is ConstI64);
  }

  /// The last block that every path to a frame passes and from which no path
  /// goes back, if a path that is not rare avoids it.
  BlockId? start() {
    final entry = _function.blocks.first.id;
    for (final id in _tree.order.reversed) {
      if (id == entry || !_framed.every((f) => _tree.dominates(id, f))) {
        continue;
      }
      final before = _reached(entry, without: id);
      if (before.any((b) {
            final block = _blocks[b]!;
            return block.end is Return && !block.cold;
          }) &&
          _reached(id).where(before.contains).every(_returns)) {
        return id;
      }
    }
    return null;
  }

  _Parts? divide(BlockId start) {
    final before = _reached(_function.blocks.first.id, without: start);
    final after = _reached(start, within: _whole);
    final kinds = RegisterAllocation(_function, _file);
    final constants = <ValueId, WordOp>{
      for (final b in before)
        for (final (id, op) in _blocks[b]!.definitions)
          if (op is ConstI64) id: op,
    };
    final header = _whole.blockTable[start]!;
    final needed = _needs(after.map((b) => _whole.blockTable[b]!));
    if (needed.any(kinds.comparisons.containsKey)) return null;
    final passed = _arrange([
      for (final v in needed)
        if (!constants.containsKey(v)) v,
      ...header.parameters,
    ], kinds.doubles);
    final signature = _function.signature;
    Set<int> positions(ValueSet kind) => {
      for (final (i, v) in passed.indexed)
        if (kind.contains(v)) i,
    };
    final passing = CallSignature(
      doubles: positions(kinds.doubles),
      references: positions(kinds.references),
      returnsDouble: signature.returnsDouble,
      returnsReference: signature.returnsReference,
      resultLanes: signature.resultLanes,
      changes: signature.changes,
    );
    if (signature.indirectResult ||
        [
          ..._file.arguments(_function.parameters.length, signature),
          ..._file.arguments(passed.length, passing),
        ].any((at) => !at.isRegister)) {
      return null;
    }
    final Declaration(:library, :name) = _function.declaration;
    final rest = Declaration(library: library, name: '$name.rest');
    final results = [
      for (var i = 0; i < max(1, signature.resultLanes.length); i++)
        ValueId(_function.valueLimit + i),
    ];
    final last = BlockId(_function.blockLimit);
    return (
      last: last,
      first: _function.withBlocks([
        for (final b in _function.blocks)
          if (before.contains(b.id))
            b.changed(
              end: b.end.mapEdges(
                (e) => e.block == start ? Edge(last, e.arguments) : e,
              ),
            ),
        BasicBlock(last, header.parameters, [
          (results.first, CallDirect(rest, passed, signature: passing)),
          for (final (i, id) in results.indexed.skip(1))
            (id, ResultLane(results.first, i)),
        ], Return(results.first, results.skip(1).toList())),
      ]),
      rest: FunctionBody(
        rest,
        _enter(header, passed, [
          for (final v in needed)
            if (constants[v] case final op?) (v, op),
        ], after),
        signature: passing,
      ),
    );
  }

  /// The blocks of the second part, which begins by taking [passed].
  Iterable<BasicBlock<WordOp>> _enter(
    BasicBlock<WordOp> header,
    List<ValueId> passed,
    List<(ValueId, WordOp)> constants,
    Set<BlockId> after,
  ) {
    final others = _whole.blocks.where(
      (b) => after.contains(b.id) && b.id != header.id,
    );
    if (!_tree.loops.containsKey(header.id)) {
      return [
        BasicBlock(header.id, passed, [
          ...constants,
          ...header.definitions,
        ], header.end),
        ...others,
      ];
    }
    final entered = {
      for (final (i, p) in header.parameters.indexed)
        p: ValueId(_whole.valueLimit + i),
    };
    return [
      BasicBlock(
        BlockId(_whole.blockLimit),
        [for (final v in passed) entered[v] ?? v],
        constants,
        Jump(Edge(header.id, entered.values)),
      ),
      BasicBlock(header.id, header.parameters, header.definitions, header.end),
      ...others,
    ];
  }

  /// What [blocks] read and do not define, without the parameters of the
  /// first.
  List<ValueId> _needs(Iterable<BasicBlock<WordOp>> blocks) {
    final defined = <ValueId>{}, read = <ValueId>{};
    for (final b in blocks) {
      defined.addAll(b.parameters);
      for (final (id, op) in b.definitions) {
        defined.add(id);
        read.addAll(op.inputs);
      }
      read.addAll(b.end.inputs);
    }
    return read.difference(defined).toList();
  }

  /// Leaves each parameter of the function where it arrives. Others take the
  /// places of those that are not [passed], and then those behind.
  List<ValueId> _arrange(List<ValueId> passed, ValueSet doubles) {
    final parameters = _function.parameters;
    final others = passed.where((v) => !parameters.contains(v)).toList();
    final places = [
      for (final p in parameters)
        if (passed.contains(p))
          p
        else
          switch (others.indexWhere(
            (v) => doubles.contains(v) == doubles.contains(p),
          )) {
            -1 => p,
            final i => others.removeAt(i),
          },
      ...others,
    ];
    while (places.isNotEmpty && !passed.contains(places.last)) {
      places.removeLast();
    }
    return places;
  }
}
