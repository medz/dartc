import 'dart:math' show max, min;

import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';

part 'src/accumulators.dart';
part 'src/bodies.dart';
part 'src/affine.dart';
part 'src/checked_updates.dart';
part 'src/cells.dart';
part 'src/chain_loops.dart';
part 'src/constructions.dart';
part 'src/boolean_returns.dart';
part 'src/bounds.dart';
part 'src/scans.dart';
part 'src/counts.dart';
part 'src/motion.dart';
part 'src/multiples.dart';
part 'src/strides.dart';
part 'src/reads.dart';
part 'src/string_outputs.dart';
part 'src/string_slices.dart';
part 'src/leaf_calls.dart';
part 'src/loads.dart';
part 'src/members.dart';
part 'src/parallel.dart';
part 'src/pressure.dart';
part 'src/projections.dart';
part 'src/ranges.dart';
part 'src/reductions.dart';
part 'src/scalars.dart';
part 'src/scopes.dart';
part 'src/throws.dart';
part 'src/values.dart';

extension MirOptimization on MirFunction {
  /// Folds local projections, turns sums of returned self calls and objects
  /// made around them into loops, and bypasses empty arms of conditionals.
  /// [addShift] is the largest left shift a register add can absorb.
  MirFunction optimize({int addShift = 0}) {
    final locals = _nonNullPaths(
      _numberValues(
        _foldLocalValues(_mergeCounters(_shareReads(_numberValues(this)))),
      ),
    );
    final branches = _foldBooleanReturns(_byteLoops(_decideRanges(locals)));
    final loops = constructInLoops(chainLoops(accumulateSums(branches)));
    final folded = foldIntegerLoops(loops, addShift);
    final live = folded.withBlocks(pruneScalars(folded.blocks));
    final short = _joinPaths(live).shortcutTransfers();
    // The thread planner measures a function of scalars alone by its calls.
    return _sinkSums(signature.references.isEmpty ? short : _walkTails(short));
  }

  /// Turns the last of several calls to the function itself into a loop, and
  /// takes out of each loop what only the first iteration has to compute.
  /// Threads divide the calls and loops of [optimize], so this follows them.
  MirFunction settleLoops() {
    final turned = _walkTails(accumulateSums(this, some: true));
    final stepped = _stepProducts(_moveOut(turned));
    return identical(stepped, this) ? this : _numberValues(stepped);
  }

  /// Bypass empty arms and expose tail returns behind identity joins.
  /// A literal or offset in a private arm can be computed before both
  /// arms pass arguments to the same join. Lowering can then
  /// select the appropriate word without an extra control transfer.
  MirFunction shortcutTransfers() {
    final forwards = <BlockId, Edge>{}, tails = <BlockId, Return>{};
    late final returning = _Returns(this, throughJoins: true);
    late final incoming = _LoopGraph(this).incoming;
    final movable = <BlockId, BasicBlock<MirOp>>{};
    final literals = <(int?, bool), BlockId>{};
    for (final block in blocks) {
      if (_literalReturn(block) case final literal?) {
        final first = literals.putIfAbsent(literal, () => block.id);
        if (first != block.id) forwards[block.id] = Edge(first);
      }
      if (block.end case Jump(:final edge)) {
        if (block.parameters.isEmpty && block.definitions.isEmpty) {
          forwards[block.id] = edge;
        } else if (block.parameters.isEmpty &&
            _selectable(block) &&
            incoming[block.id]?.length == 1) {
          movable[block.id] = block;
        } else if (block.definitions.lastOrNull
            case (final id, StaticCall(:final target))
            when target == declaration && returning.value(block.end) == id) {
          // A conditional expression can hide a tail transfer behind a join.
          // Expose it before bounding the stack for a native worker.
          tails[block.id] = Return(id);
        }
      }
    }
    // A loop can leave the recursive arms' old return block unreachable.
    if (forwards.isEmpty && tails.isEmpty && movable.isEmpty) {
      return withBlocks(_reachable(blocks));
    }
    Edge forward(Edge edge) => forwards[edge.block] ?? edge;
    Edge arm(Edge edge) => switch (movable[edge.block]?.end) {
      Jump(:final edge) => edge,
      _ => forward(edge),
    };
    final forwarded = <BasicBlock<MirOp>>[];
    for (final block in blocks) {
      var definitions = block.definitions;
      Transfer end = block.end;
      switch (end) {
        case Branch(:final condition, :final yes, :final no):
          final a = movable[yes.block], b = movable[no.block];
          if ((a != null || b != null) && arm(yes).block == arm(no).block) {
            definitions = [
              ...definitions,
              ...?a?.definitions,
              ...?b?.definitions,
            ];
            end = Branch(condition, arm(yes), arm(no));
          } else {
            end = Branch(condition, forward(yes), forward(no));
          }
        case Jump(:final edge):
          end = tails[block.id] ?? Jump(forward(edge));
        case Return() || Catch():
          break;
      }
      forwarded.add(
        BasicBlock(
          block.id,
          block.parameters,
          definitions,
          end,
          cold: block.cold,
        ),
      );
    }
    return withBlocks(_reachable(forwarded));
  }
}

/// The word, or null for a null reference, that is all [block] returns.
(int?, bool)? _literalReturn(BasicBlock<MirOp> block) =>
    switch ((block.parameters, block.definitions, block.end)) {
      ([], [(final id, final op)], Return(:final value)) when value == id =>
        switch (op) {
          IntLiteral(:final value) => (value, block.cold),
          NullLiteral() => (null, block.cold),
          _ => null,
        },
      _ => null,
    };

// A register plus a literal cannot trap or read memory. Like a literal,
// its evaluation is unobservable on the path that discards the result.
bool _selectable(BasicBlock<MirOp> block) => switch (block.definitions) {
  [(_, IntLiteral() || NullLiteral())] => true,
  [
    (final id, IntLiteral()),
    (_, IntAdd(:final right) || IntSubtract(:final right)),
  ] =>
    id == right,
  _ => false,
};

MirFunction _byteLoops(MirFunction body) {
  for (final b in body.blocks) {
    for (final (_, op) in b.definitions) {
      if (op is NewByteList) return optimizeByteLoops(body);
    }
  }
  return body;
}

/// Only the result is needed in production. [onIntermediate] observes
/// the graphs after checking indices, filling, scanning and counting.
/// Counting changes the exit, so the last two passes both inspect the
/// join before counting.
MirFunction optimizeByteLoops(
  MirFunction body, {
  void Function(MirFunction)? onIntermediate,
}) {
  body = _simplifyIndexChecks(body);
  onIntermediate?.call(body);
  body = _fillBitRuns(body);
  onIntermediate?.call(body);
  body = _scanByteRuns(body);
  onIntermediate?.call(body);
  final graph = _LoopGraph(body);
  body = _countZeroSuffixes(graph);
  onIntermediate?.call(body);
  return _reduceProductWrites(graph, body);
}

Map<ValueId, int> _useCounts(MirFunction body) {
  final counts = <ValueId, int>{};
  void read(ValueId id) => counts[id] = (counts[id] ?? 0) + 1;
  for (final b in body.blocks) {
    for (final (_, op) in b.definitions) {
      op.inputs.forEach(read);
    }
    b.end.inputs.forEach(read);
  }
  return counts;
}

/// Index one immutable function. A rewrite starts with a new graph.
/// Keep parallel edges distinct when checking for a single predecessor.
final class _LoopGraph(final MirFunction body) {
  late final blocks = body.indexBlocks();
  late final ops = body.indexDefinitions();
  late final incoming = _predecessors();
  late final arguments = _arguments();

  Map<ValueId, List<ValueId>> _arguments() {
    final sources = <ValueId, List<ValueId>>{};
    for (final b in body.blocks) {
      for (final e in b.end.edges) {
        final parameters = blocks[e.block]!.parameters;
        for (final (i, arg) in e.arguments.indexed) {
          (sources[parameters[i]] ??= []).add(arg);
        }
      }
    }
    return sources;
  }

  Map<BlockId, List<BasicBlock<MirOp>>> _predecessors() {
    final entries = <BlockId, List<BasicBlock<MirOp>>>{};
    for (final b in body.blocks) {
      for (final edge in b.end.edges) {
        (entries[edge.block] ??= []).add(b);
      }
    }
    return entries;
  }
}

/// A result returned directly or through an identity block. Tail calls
/// can cross a sequence of such joins. Each join enters the worklist once.
final class _Returns(MirFunction body, {bool throughJoins = false}) {
  final _blocks = <BlockId>{};

  this {
    final incoming = <BlockId, List<BlockId>>{};
    for (final block in body.blocks) {
      if (block.definitions.isNotEmpty || block.parameters.length != 1) {
        continue;
      }
      final p = block.parameters.single;
      switch (block.end) {
        case Return(:final value) when value == p:
          _blocks.add(block.id);
        case Jump(edge: Edge(block: final next, arguments: [final value]))
            when throughJoins && value == p:
          (incoming[next] ??= []).add(block.id);
        default:
          break;
      }
    }
    if (incoming.isNotEmpty) {
      final pending = _blocks.toList();
      while (pending.isNotEmpty) {
        final previous = incoming[pending.removeLast()];
        if (previous == null) continue;
        for (final id in previous) {
          if (_blocks.add(id)) pending.add(id);
        }
      }
    }
  }

  ValueId? value(Transfer end) => switch (end) {
    Return(:final value) => value,
    Jump(edge: Edge(:final block, arguments: [final value]))
        when _blocks.contains(block) =>
      value,
    _ => null,
  };
}

MirFunction _foldLocalValues(MirFunction body) {
  final cells = <ValueId, BlockId>{};
  final native = <ValueId, Declaration>{};
  final records = <ValueId, List<ValueId>>{};
  final projections = <ValueId, ProjectRecord>{};
  final aliases = <ValueId, ValueId>{};
  for (final block in body.blocks) {
    final stores = <BindingWord, ValueId>{};
    for (final (id, op) in block.definitions) {
      switch (op) {
        case WriteBinding(:final word, :final value):
          stores[word] = value;
        case ReadBinding(:final word):
          if (stores[word] case final value?) aliases[id] = value;
        case MirOp(effects: Effects(calls: true)):
          stores.clear();
        case FunctionReference(:final target)
            when target == nativeFree || target == nativeAllocate:
          native[id] = target;
        case NewCells() || NewInstance(storage: .frame):
          cells[id] = block.id;
        case ConstructRecord(:final fields):
          records[id] = fields;
        case ProjectRecord():
          projections[id] = op;
        default:
          break;
      }
    }
  }
  if (records.isEmpty && native.isEmpty && aliases.isEmpty) {
    return cells.isEmpty ? body : _promoteCells(body, cells);
  }
  for (final MapEntry(:key, :value) in projections.entries) {
    if (records[value.record] case final fields?) {
      aliases[key] = fields[value.index];
    }
  }

  MirOp direct(MirOp op) {
    if (op case Invoke(:final function, :final arguments)
        when native.containsKey(function)) {
      return StaticCall(native[function]!, arguments);
    }
    return op;
  }

  final retained = {
    if (body.signature.returnsLanes)
      for (final block in body.blocks)
        if (block.end case Return(:final value)) value,
  };
  // Each alias points to a strict dominator, which can occur later in
  // the block list. Resolve after discovery and shorten shared paths.
  ValueId use(ValueId id) {
    var value = id;
    for (var next = aliases[value]; next != null; next = aliases[value]) {
      value = next;
    }
    if (value != id) aliases[id] = value;
    return value;
  }

  final projected = body.withBlocks([
    for (final block in body.blocks)
      BasicBlock(block.id, block.parameters, [
        for (final (id, op) in block.definitions)
          if ((op is! ConstructRecord || retained.contains(id)) &&
              !aliases.containsKey(id))
            (id, (direct(op)).withInputs(use)),
      ], mapTransfer(block.end, use, (id) => id)),
  ]);
  return cells.isEmpty ? projected : _promoteCells(projected, cells);
}

MirFunction _joinPaths(MirFunction body) {
  final aliases = <ValueId, ValueId>{};
  final blocks = _joinBlocks(body.blocks, aliases);
  if (blocks.length == body.blocks.length) return body;
  final joined = body.withBlocks(blocks);
  final named = aliases.isEmpty
      ? joined
      : _substitute(joined, const {}, joined.valueLimit, aliases: aliases);
  return named.withBlocks(pruneScalars(named.blocks));
}

/// A block that only one jump reaches continues the block of that jump. Its
/// parameters are other names for the arguments, added to [aliases].
List<BasicBlock<MirOp>> _joinBlocks(
  List<BasicBlock<MirOp>> live,
  Map<ValueId, ValueId> aliases,
) {
  final byId = {for (final b in live) b.id: b};
  final entries = <BlockId, int>{live.first.id: 1};
  for (final b in live) {
    for (final e in b.end.edges) {
      entries[e.block] = (entries[e.block] ?? 0) + 1;
    }
  }
  BasicBlock<MirOp>? next(Transfer end) =>
      end is Jump && entries[end.edge.block] == 1 ? byId[end.edge.block] : null;
  final joined = {for (final b in live) ?next(b.end)?.id};
  if (joined.isEmpty) return live;
  return [
    for (final b in live)
      if (!joined.contains(b.id)) _continued(b, next, aliases),
  ];
}

BasicBlock<MirOp> _continued(
  BasicBlock<MirOp> first,
  BasicBlock<MirOp>? Function(Transfer) next,
  Map<ValueId, ValueId> aliases,
) {
  final definitions = [...first.definitions];
  var end = first.end;
  for (var b = next(end); b != null; b = next(end)) {
    for (final (i, parameter) in b.parameters.indexed) {
      aliases[parameter] = end.edges.single.arguments[i];
    }
    definitions.addAll(b.definitions);
    end = b.end;
  }
  return BasicBlock(
    first.id,
    first.parameters,
    definitions,
    end,
    cold: first.cold,
  );
}

Iterable<BasicBlock<MirOp>> _reachable(Iterable<BasicBlock<MirOp>> blocks) {
  final byId = {for (final b in blocks) b.id: b};
  final live = <BlockId>{}, pending = [blocks.first.id];
  while (pending.isNotEmpty) {
    final id = pending.removeLast();
    if (live.add(id)) pending.addAll(byId[id]!.end.edges.map((e) => e.block));
  }
  return blocks.where((b) => live.contains(b.id));
}

/// Reuse a known null word at a void exit. The call and all preceding
/// effects stay in place. Frame ownership and the ABI still decide
/// whether allocation can turn this into a tail transfer.
void forwardVoidExits(
  Map<Declaration, MirFunction> bodies, {
  required Set<Declaration> returnsNull,
  required Declaration terminates,
  bool exitsProcess = false,
}) {
  final known = {
    ...returnsNull,
    for (final f in bodies.values)
      if (_wordResult(f.signature) &&
          f.blocks.every((b) => b.end is! Return || _voidExit(b, terminates)))
        f.declaration,
  };
  // A batched command returns an error to its owner. Only the standalone
  // service exits the process, so only it can end a caller's continuation.
  final exits = <Declaration>{
    if (exitsProcess) ...{
      terminates,
      for (final f in bodies.values)
        if (_exitsThrough(f, terminates)) f.declaration,
    },
  };
  bodies.updateAll(
    (_, f) => _shareFailures(_forwardVoid(f, known, exits), terminates),
  );
}

/// Identical terminal checks can share one diagnostic and call. A live
/// binding, a different signature or any extra effect keeps its own exit.
MirFunction _shareFailures(MirFunction body, Declaration service) {
  final seen = <(String, CallSignature), BlockId>{};
  final shared = <BlockId, BlockId>{};
  for (final b in body.blocks.reversed) {
    if (b.parameters.isNotEmpty ||
        b.definitions.length != 2 ||
        !_voidExit(b, service)) {
      continue;
    }
    final (message, text) = b.definitions.first;
    final call = b.definitions.last.$2;
    if (text is! StringLiteral ||
        call is! StaticCall ||
        call.arguments.length != 1 ||
        call.arguments.single != message) {
      continue;
    }
    final key = (text.text, call.signature);
    final block = seen.putIfAbsent(key, () => b.id);
    if (block != b.id) shared[b.id] = block;
  }
  if (shared.isEmpty) return body;
  return body.withBlocks([
    for (final b in body.blocks)
      if (!shared.containsKey(b.id))
        BasicBlock(
          b.id,
          b.parameters,
          b.definitions,
          mapTransfer(b.end, (v) => v, (id) => shared[id] ?? id),
          cold: b.cold,
        ),
  ]);
}

bool _exitsThrough(MirFunction f, Declaration terminates) {
  bool exits(MirOp op) => op is StaticCall && op.target == terminates;
  var found = false;
  for (final b in f.blocks) {
    if (b.end is! Return) continue;
    if (!b.definitions.any((d) => exits(d.$2))) return false;
    found = true;
  }
  return found;
}

// A proven null uses the same word and return register for both a
// reference and a scalar. A void declaration alone says nothing about it.
bool _wordResult(CallSignature s) => !s.returnsDouble && !s.returnsLanes;

bool _voidExit(BasicBlock<MirOp> b, [Declaration? terminates]) =>
    switch ((b.definitions.lastOrNull, b.end)) {
      ((final id, NullLiteral()), Return(:final value)) => id == value,
      ((final id, StaticCall(:final target)), Return(:final value)) =>
        id == value && target == terminates,
      _ => false,
    };

MirFunction _forwardVoid(
  MirFunction f,
  Set<Declaration> known,
  Set<Declaration> exits,
) {
  if (!_wordResult(f.signature)) return f;
  late final voidBlocks = {
    for (final b in f.blocks)
      if (b.definitions.length == 1 && _voidExit(b)) b.id,
  };
  final failures = <BlockId>{};
  List<BasicBlock<MirOp>>? changed;
  for (final (i, b) in f.blocks.indexed) {
    final defs = b.definitions;
    final last = switch (b.end) {
      Return() when _voidExit(b) => defs.length - 2,
      Jump() => defs.length - 1,
      _ => -1,
    };
    if (last < 0) continue;
    if (defs[last] case (final id, StaticCall(:final target, :final signature))
        when _wordResult(signature)) {
      final end = b.end;
      if (!exits.contains(target) &&
          (!known.contains(target) ||
              end is Jump && !voidBlocks.contains(end.edge.block))) {
        continue;
      }
      if (exits.contains(target)) failures.add(b.id);
      changed ??= [...f.blocks];
      changed[i] = BasicBlock(
        b.id,
        b.parameters,
        defs.take(last + 1),
        Return(id),
        cold: b.cold,
      );
    }
  }
  if (changed == null) return f;
  // Keep the success path contiguous. A preceding block belongs to
  // the diagnostic only if all its continuations do. One reverse
  // walk suffices, leaving any back edge at its original temperature.
  if (failures.isNotEmpty) {
    for (var i = changed.length - 1; i > 0; i--) {
      final b = changed[i];
      if (failures.contains(b.id) ||
          b.end is! Return &&
              b.end.edges.every((e) => failures.contains(e.block))) {
        failures.add(b.id);
        changed[i] = BasicBlock(
          b.id,
          b.parameters,
          b.definitions,
          b.end,
          cold: true,
        );
      }
    }
  }
  return f.withBlocks(_reachable(changed));
}
