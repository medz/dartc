part of '../dartc_optimize.dart';

/// Reads each place once while nothing can change it. A String never
/// changes, so one read of its length serves every block it dominates.
MirFunction _shareReads(MirFunction body) {
  final kinds = _readAgain(body);
  if (kinds.isEmpty) return body;
  final dominators = body.dominators;
  // Moving reads before a loop preserves the read kinds and the edges.
  final known = _KnownReads(_enterHeaders(body, dominators), kinds);
  final entered = known.body;
  final reads = <(ValueId, int), List<(BlockId, ValueId)>>{};
  final aliases = known.aliases;
  // A dominator can follow the blocks it dominates in the list.
  for (final b in entered.blocks) {
    for (final (id, op) in b.definitions) {
      if (op case StringLength(:final value, :final wideTag)) {
        (reads[(value, wideTag)] ??= []).add((b.id, id));
      }
    }
  }
  for (final same in reads.values) {
    for (var i = 0; i < same.length; i++) {
      final (block, id) = same[i];
      for (var j = 0; j < same.length; j++) {
        final (above, first) = same[j];
        if (above == block ? j < i : dominators.dominates(above, block)) {
          aliases[id] = first;
          break;
        }
      }
    }
  }
  return identical(entered, body) && aliases.isEmpty
      ? body
      : _substitute(entered, const {}, entered.valueLimit, aliases: aliases);
}

/// A loop's header runs whenever the loop is entered. What it reads from
/// outside can move before the loop if the loop never changes it. An object
/// has all the fields that its class is known to have, so another block's read
/// can follow. So can one that every trip passes, if no test before it can tell
/// what the object is and no usual call takes the registers. Inner headers come first and a read can leave every loop.
MirFunction _enterHeaders(MirFunction body, Dominators<MirOp> dominators) {
  if (dominators.loops.isEmpty) return body;
  final loops = _Loops(_LoopGraph(body), dominators);
  // Where reads have moved, and the blocks that this changed.
  final moved = <ValueId, BlockId>{};
  final changed = <BlockId, List<(ValueId, MirOp)>>{};
  List<(ValueId, MirOp)> definitions(BlockId block) =>
      changed[block] ?? body.blockTable[block]!.definitions;
  late final references = body.references;
  for (final header in dominators.order.reversed) {
    final inside = loops.blocks(header);
    if (inside.isEmpty) continue;
    final before = loops.entering(header).singleOrNull;
    if (before == null || before.end is! Jump) continue;
    final last = <ValueId, int>{};
    for (final (_, op) in definitions(header)) {
      if (op case ReadField(:final receiver, :final field, :final size)) {
        last[receiver] = max(max(field, size - 1), last[receiver] ?? 0);
      }
    }
    final ends = dominators.predecessors(header).where(inside.contains);
    final calls = inside.any((b) => _calls(loops.graph.blocks[b]!));
    bool isPassed(BlockId b) =>
        !calls && ends.every((e) => dominators.dominates(b, e));
    final tested = _Tested(loops, header, () => references);
    bool isOutside(ValueId v) =>
        !inside.contains(moved[v] ?? loops.homes.block(v));
    bool leaves(BlockId block, MirOp op) {
      if (op
          case StringLength(:final value) || ElementCount(array: final value)) {
        return block == header && isOutside(value);
      }
      final place = _readPlace(op);
      if (place == null || place.index != null) return false;
      return isOutside(place.owner) &&
          loops.changes(header).keeps(place) &&
          ((place.field ?? 0) <= (last[place.owner] ?? -1) ||
              isPassed(block) && !tested.tells(place.owner));
    }

    for (final block in dominators.inOrder(header)) {
      final own = definitions(block);
      final moving = <(ValueId, MirOp)>[], staying = <(ValueId, MirOp)>[];
      for (final d in own) {
        if (leaves(block, d.$2)) {
          moving.add(d);
          moved[d.$1] = before.id;
        } else {
          staying.add(d);
        }
      }
      tested.add(loops.graph.blocks[block]!.end);
      if (moving.isEmpty) continue;
      changed[before.id] = [...definitions(before.id), ...moving];
      changed[block] = staying;
    }
  }
  if (changed.isEmpty) return body;
  return body.withBlocks([
    for (final b in body.blocks)
      if (changed[b.id] case final own?) b.changed(definitions: own) else b,
  ]);
}

bool _calls(BasicBlock<MirOp> block) =>
    !block.cold &&
    block.definitions.any((d) => d.$2.effects.calls || d.$2.effects.collects);

/// The objects that the tests in a loop can tell something of.
final class _Tested(
  final _Loops _loops,
  final BlockId _header,
  final Set<ValueId> Function() _references,
) {
  late final _ops = _loops.graph.ops;
  final _objects = <ValueId>{}, _numbers = <ValueId>{};
  bool _all = false;

  /// Whether a flag is followed that comes from the trip before.
  bool _carries = false;

  void add(Transfer end) {
    switch (end) {
      case Branch(:final condition):
        _follow(condition);
      case Catch():
        _all = true;
      case Jump() || Return() || Stop() || Unreachable():
        break;
    }
  }

  /// A flag can go with an object. One that ways through the loop pass on
  /// tells what they do, and what led to them was tested before. What led to
  /// one from the trip before was not, so that must not come from several ways.
  /// A test of what an object holds tells nothing of the object.
  void _follow(ValueId v) {
    switch (_ops[v]) {
      case null when _isMadeInside(v):
        _loops.graph.arguments[v]!.where(_objects.add).forEach(_follow);
      case null when !_carries && _loops.homes.block(v) == _header:
        _carries = true;
        _loops.graph.arguments[v]!.where(_objects.add).forEach(_follow);
        _carries = false;
      case null:
        _all = true;
      case IntLess(:final left, :final right) ||
          IntBelow(:final left, :final right):
        _compare(left);
        _compare(right);
      case final op:
        for (final v in op.inputs) {
          if (_objects.add(v) && !_references().contains(v) && !_isHeld(v)) {
            _follow(v);
          }
        }
    }
  }

  /// Whether [v] is a number or an object that another one holds, other than
  /// the code of a function, which tells what the function holds.
  bool _isHeld(ValueId v) => switch (_ops[v]) {
    ReadField(:final field, :final reference) => field > 0 || reference,
    ReadElement() || ReadSpan() || StringLength() => true,
    _ => false,
  };

  bool _isMadeInside(ValueId v) {
    if (_carries) return false;
    final home = _loops.homes.block(v);
    return home != _header && _loops.blocks(_header).contains(home);
  }

  /// The size of a number that an object holds, a counter or a length tells
  /// nothing of any object.
  void _compare(ValueId v) {
    if (!_numbers.add(v)) return;
    if (_isHeld(v)) return;
    switch (_ops[v]) {
      case null:
        break;
      case IntAdd(:final left, :final right) ||
          IntSubtract(:final left, :final right):
        _compare(left);
        _compare(right);
      default:
        _follow(v);
    }
  }

  /// Whether a test can be what lets the program take [object] for what it is,
  /// itself or by the objects that it comes from.
  bool tells(ValueId object) {
    if (_all) return true;
    final from = {object}, open = [object];
    while (open.isNotEmpty) {
      final v = open.removeLast(), op = _ops[v];
      if (_objects.contains(v) ||
          op == null && !_loops.graph.body.parameters.contains(v)) {
        return true;
      }
      open.addAll([
        for (final v in op?.inputs ?? const <ValueId>[])
          if (_references().contains(v) && from.add(v)) v,
      ]);
    }
    return false;
  }
}
