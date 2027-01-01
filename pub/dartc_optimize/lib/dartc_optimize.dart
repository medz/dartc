/// Rewrites functions in MIR to do the same with less.
library;

import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';

part 'src/accumulators.dart';
part 'src/affine.dart';
part 'src/bit_sums.dart';
part 'src/bit_values.dart';
part 'src/bit_widths.dart';
part 'src/bodies.dart';
part 'src/bounds.dart';
part 'src/busy.dart';
part 'src/carries.dart';
part 'src/cells.dart';
part 'src/checks.dart';
part 'src/chosen.dart';
part 'src/cipher_box.dart';
part 'src/cipher_rounds.dart';
part 'src/claims.dart';
part 'src/constant_fields.dart';
part 'src/constructions.dart';
part 'src/decided.dart';
part 'src/divided.dart';
part 'src/equals.dart';
part 'src/facts.dart';
part 'src/failures.dart';
part 'src/fitted_calls.dart';
part 'src/frameless.dart';
part 'src/half_words.dart';
part 'src/joined_values.dart';
part 'src/known.dart';
part 'src/last_calls.dart';
part 'src/leaf.dart';
part 'src/leaf_calls.dart';
part 'src/limits.dart';
part 'src/loads.dart';
part 'src/local_objects.dart';
part 'src/motion.dart';
part 'src/names.dart';
part 'src/parallel.dart';
part 'src/parameters.dart';
part 'src/passed_objects.dart';
part 'src/polynomials.dart';
part 'src/products.dart';
part 'src/pruning.dart';
part 'src/ranges.dart';
part 'src/reads.dart';
part 'src/reads_ahead.dart';
part 'src/recognized.dart';
part 'src/reductions.dart';
part 'src/repeats.dart';
part 'src/rotation.dart';
part 'src/scalars.dart';
part 'src/separate.dart';
part 'src/shifts.dart';
part 'src/sole_calls.dart';
part 'src/throw_ends.dart';
part 'src/throws.dart';
part 'src/unit_texts.dart';
part 'src/united.dart';
part 'src/unused.dart';
part 'src/values.dart';
part 'src/whole_lanes.dart';
part 'src/write_backs.dart';
part 'src/writes.dart';

extension MirOptimization on MirFunction {
  /// Folds local projections, turns sums of returned self calls and objects
  /// made around them into loops, and bypasses empty arms of conditionals.
  MirFunction optimize() {
    final ended = _endFailures(this), numbered = _numberValues(ended);
    final units = _compareUnits(numbered);
    final shared = _foldLocalValues(_shareCalls(_shareReads(units)));
    // Where the passes so far changed nothing, numbering again changes nothing.
    final known = _nonNullPaths(
      identical(shared, ended) ? shared : _numberValues(shared),
    );
    final led = _passDecided(known);
    // Where paths went away, what still joins can be one value.
    final locals =
        identical(led, known) && known.blocks.length == shared.blocks.length
        ? known
        : _numberValues(led);
    final branches = _decideRanges(locals);
    final loops = _constructInLoops(_accumulateSums(branches));
    final folded = _foldIntegerLoops(loops);
    final live = folded.withBlocks(pruneScalars(folded.blocks));
    final short = _joinBounds(_joinEqual(live).shortcutTransfers());
    // The thread planner measures a function of scalars alone by its calls.
    return signature.references.isEmpty ? short : _walkTails(short);
  }

  /// Turns the last of several calls to the function itself into a loop, and
  /// takes out of each loop what only the first iteration has to compute and
  /// only the last one has to write.
  /// Threads divide the calls and loops of [optimize], so this follows them.
  MirFunction settleLoops() {
    final turned = _readAhead(_walkTails(_accumulateSums(this, some: true)));
    final checked = _limitLoops(_checkAtOnce(turned));
    final chosen = _separate(_testAhead(_writeBack(checked)));
    final moved = _shiftAtOnce(_passWhole(_moveOut(chosen)));
    return identical(moved, this) ? this : _numberValues(moved);
  }

  /// Bypass empty arms and expose tail returns behind identity joins.
  /// A literal or offset in a private arm can be computed before both
  /// arms pass arguments to the same join. Lowering can then
  /// select the appropriate word without an extra control transfer.
  MirFunction shortcutTransfers() {
    final forwards = <BlockId, Edge>{}, tails = <BlockId, Return>{};
    late final returning = _Returns(this, throughJoins: true);
    final movable = <BlockId, BasicBlock<MirOp>>{};
    final usual = <Object, BlockId>{}, cold = <Object, BlockId>{};
    final caught = _caughtTargets(blocks);
    for (final block in blocks) {
      if (_literalReturn(block) case final literal?
          when !caught.contains(block.id)) {
        final literals = block.cold ? cold : usual;
        final first = literals.putIfAbsent(literal, () => block.id);
        if (first != block.id) forwards[block.id] = Edge(first);
      }
      if (block.end case Jump(:final edge)) {
        if (block.parameters.isEmpty && block.definitions.isEmpty) {
          forwards[block.id] = edge;
        } else if (block.parameters.isEmpty &&
            _selectable(block) &&
            incoming.count(block.id) == 1) {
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
    var nextValue = valueLimit, counts = false;
    for (final block in blocks) {
      List<(ValueId, MirOp)>? definitions;
      Transfer end = block.end;
      switch (end) {
        case Branch(:final condition, :final yes, :final no):
          final a = movable[yes.block], b = movable[no.block];
          if ((a != null || b != null) && arm(yes).block == arm(no).block) {
            definitions = [
              ...block.definitions,
              ...?a?.definitions,
              ...?b?.definitions,
            ];
            end = Branch(condition, arm(yes), arm(no));
          } else {
            end = _redirect(end, forward(yes), forward(no));
          }
          if (_counted(end, operations, nextValue)
              case (final jump, final sums)?) {
            counts = true;
            nextValue += sums.length;
            definitions = [...definitions ?? block.definitions, ...sums];
            end = jump;
          }
        case Jump(:final edge):
          final to = forwards[edge.block];
          end = tails[block.id] ?? (to == null ? end : Jump(to));
        case Return() || Catch() || Stop() || Unreachable():
          break;
      }
      forwarded.add(
        identical(end, block.end)
            ? block
            : block.changed(definitions: definitions, end: end),
      );
    }
    final next = withBlocks(_reachable(forwarded));
    return counts ? _joinPaths(next) : next;
  }
}

/// A branch after forwarding both edges. Their arguments can differ even
/// when they lead to the same block.
Transfer _redirect(Branch branch, Edge yes, Edge no) {
  if (_isSame(yes, no)) return Jump(yes);
  if (identical(yes, branch.yes) && identical(no, branch.no)) return branch;
  return Branch(branch.condition, yes, no);
}

bool _isSame(Edge a, Edge b) =>
    a.block == b.block &&
    a.arguments.indexed.every((v) => v.$2 == b.arguments[v.$1]);

/// The destinations of caught calls, which nothing but the call may enter.
Set<BlockId> _caughtTargets(List<BasicBlock<MirOp>> blocks) => {
  for (final block in blocks)
    if (block.end case final Catch end)
      for (final edge in end.edges) edge.block,
};

/// The word, or null for a null reference, that is all [block] returns.
/// The number that [block] only returns, or [Null].
Object? _literalReturn(BasicBlock<MirOp> block) =>
    switch ((block.parameters, block.definitions, block.end)) {
      ([], [(final id, final op)], Return(:final value)) when value == id =>
        switch (op) {
          IntLiteral(:final value) => value,
          NullLiteral() => Null,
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

/// Index one immutable function. A rewrite starts with a new graph.
/// Keep parallel edges distinct when checking for a single predecessor.
final class _LoopGraph(final MirFunction body) {
  NumberedBlocks<MirOp> get blocks => body.blockTable;
  ValueTable<MirOp> get ops => body.operations;
  Incoming<MirOp> get incoming => body.incoming;
  ValueTable<List<ValueId>> get arguments => body.arguments;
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
  final records = <ValueId, List<ValueId>>{}, lanes = <ValueId, int>{};
  final projections = <ValueId, ProjectRecord>{};
  final aliases = <ValueId, ValueId>{};
  for (final block in body.blocks) {
    final stores = <BindingWord, ValueId>{};
    for (final (id, op) in block.definitions) {
      switch (op) {
        case StaticCall(:final signature) || Invoke(:final signature):
          stores.clear();
          lanes[id] = signature.resultLanes.length;
        case WriteBinding(:final word, :final value):
          stores[word] = value;
        case ReadBinding(:final word):
          if (stores[word] case final value?) aliases[id] = value;
        case MirOp(effects: Effects(calls: true)):
          stores.clear();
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
  if (records.isEmpty && aliases.isEmpty) {
    return cells.isEmpty ? body : _promoteCells(body, cells);
  }
  for (final MapEntry(:key, :value) in projections.entries) {
    if (records[value.record] case final fields?) {
      aliases[key] = fields[value.index];
    }
  }
  records.forEach((id, fields) {
    if (_reassembled(fields, projections, lanes) case final call?) {
      aliases[id] = call;
    }
  });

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
      block.changed(
        definitions: [
          for (final (id, op) in block.definitions)
            if ((op is! ConstructRecord || retained.contains(id)) &&
                !aliases.containsKey(id))
              (id, op.withInputs(use)),
        ],
        end: mapTransfer(block.end, use),
      ),
  ]);
  return cells.isEmpty ? projected : _promoteCells(projected, cells);
}

/// The call that returned [fields] in this order, and nothing else. [lanes] has
/// the number of its results.
ValueId? _reassembled(
  List<ValueId> fields,
  Map<ValueId, ProjectRecord> projections,
  Map<ValueId, int> lanes,
) {
  final call = projections[fields.first]?.record;
  bool isLane((int, ValueId) field) => switch (projections[field.$2]) {
    ProjectRecord(:final record, :final index) =>
      record == call && index == field.$1,
    null => false,
  };
  return lanes[call] == fields.length && fields.indexed.every(isLane)
      ? call
      : null;
}

MirFunction _joinPaths(MirFunction body) {
  final aliases = <ValueId, ValueId>{};
  final blocks = _joinBlocks(body, aliases);
  if (identical(blocks, body.blocks)) return body;
  final joined = body.withBlocks(blocks);
  final named = aliases.isEmpty
      ? joined
      : _substitute(joined, const {}, joined.valueLimit, aliases: aliases);
  return named.withBlocks(pruneScalars(named.blocks));
}

/// A block that only one jump reaches continues the block of that jump. Its
/// parameters are other names for the arguments, added to [aliases].
List<BasicBlock<MirOp>> _joinBlocks(
  MirFunction body,
  Map<ValueId, ValueId> aliases,
) {
  final first = body.blocks.first.id;
  BasicBlock<MirOp>? next(Transfer end) {
    if (end is! Jump) return null;
    final id = end.edge.block;
    return id != first && body.incoming.count(id) == 1
        ? body.blockTable[id]
        : null;
  }

  final joined = {for (final b in body.blocks) ?next(b.end)?.id};
  if (joined.isEmpty) return body.blocks;
  return [
    for (final b in body.blocks)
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
  return first.changed(definitions: definitions, end: end);
}

List<BasicBlock<MirOp>> _reachable(List<BasicBlock<MirOp>> blocks) {
  final byId = NumberedBlocks(blocks), live = Uint8List(byId.limit);
  final pending = [blocks.first.id];
  var count = 0;
  while (pending.isNotEmpty) {
    final id = pending.removeLast();
    if (live[id.index] != 0) continue;
    live[id.index] = 1;
    count++;
    for (final edge in byId[id]!.end.edges) {
      pending.add(edge.block);
    }
  }
  return count == blocks.length
      ? blocks
      : [
          for (final b in blocks)
            if (live[b.id.index] != 0) b,
        ];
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
    terminates,
    for (final f in bodies.values)
      if (_wordResult(f.signature)) f.declaration,
  };
  final returned = {for (final f in bodies.values) f.declaration: _returned(f)};
  // What stays returns null, or what another one that stays returns.
  bool isRefuted(Declaration id) =>
      returned.containsKey(id) &&
      !(returned[id]?.every(known.contains) ?? false);
  for (var count = 0; count != known.length;) {
    count = known.length;
    known.removeWhere(isRefuted);
  }
  // A batched command returns an error to its owner. Only the standalone
  // service exits the process, so only it can end a caller's continuation.
  final exits = <Declaration>{
    if (exitsProcess) ...{
      terminates,
      for (final f in bodies.values)
        if (_exitsThrough(f, terminates)) f.declaration,
    },
  };
  bodies.updateAll((_, f) => _forwardVoid(f, known, exits));
}

/// The functions whose results [f] returns beside null, or null if it returns
/// anything else.
Set<Declaration>? _returned(MirFunction f) {
  final values = {
    for (final b in f.blocks)
      if (b.end case Return(:final value)) value,
  };
  final targets = <Declaration>{}, pending = values.toList();
  while (pending.isNotEmpty) {
    final value = pending.removeLast();
    switch (f.operations[value]) {
      case NullLiteral():
        break;
      case StaticCall(:final target):
        targets.add(target);
      default:
        // A handler gets what was thrown from no edge.
        final passed = f.arguments[value];
        if (passed == null || f.parameters.contains(value)) return null;
        pending.addAll(passed.where(values.add));
    }
  }
  return targets;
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

bool _isNull(MirFunction f, ValueId? value) =>
    value != null && f.operations[value] is NullLiteral;

/// The place of the last operation of [b] that does something.
int _lastWork(BasicBlock<MirOp> b) =>
    b.definitions.lastIndexWhere((d) => d.$2 is! NullLiteral);

MirFunction _forwardVoid(
  MirFunction f,
  Set<Declaration> known,
  Set<Declaration> exits,
) {
  if (!_wordResult(f.signature)) return f;
  late final returns = _Returns(f, throughJoins: true);
  late final voidBlocks = {
    for (final b in f.blocks)
      if (_lastWork(b) < 0 && _isNull(f, returns.value(b.end))) b.id,
  };
  bool leaves(Transfer end) =>
      returns.value(end) != null ||
      end is Jump && voidBlocks.contains(end.edge.block);
  // Exits share the way out of a frame that other calls need. Each would have
  // to leave it by itself.
  late final keepsFrame = f.blocks.any(
    (b) =>
        !b.cold &&
        b.definitions
            .take(leaves(b.end) ? max(0, _lastWork(b)) : b.definitions.length)
            .any((d) => d.$2.effects.calls),
  );
  bool isVoid(Transfer end) => switch (end) {
    Jump(:final edge) =>
      !keepsFrame &&
          (voidBlocks.contains(edge.block) || _isNull(f, returns.value(end))),
    _ => true,
  };
  final failures = <BlockId>{};
  List<BasicBlock<MirOp>>? changed;
  for (final (i, b) in f.blocks.indexed) {
    final defs = b.definitions;
    final last = switch (b.end) {
      Return(:final value) when !_isNull(f, value) => -1,
      Return() => _lastWork(b),
      Jump() => _lastWork(b),
      _ => -1,
    };
    if (last < 0) continue;
    if (defs[last] case (final id, StaticCall(:final target, :final signature))
        when _wordResult(signature)) {
      if (!exits.contains(target) &&
          !(known.contains(target) && isVoid(b.end))) {
        continue;
      }
      if (exits.contains(target)) failures.add(b.id);
      changed ??= [...f.blocks];
      changed[i] = b.changed(definitions: defs.take(last + 1), end: Return(id));
    }
  }
  if (changed == null) return f;
  // Keep the success path contiguous.
  _cool(changed, failures);
  return f.withBlocks(_reachable(changed));
}
