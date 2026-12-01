import 'package:dartc_compiler/hir.dart';

typedef _Slot = (HirNew, HirField);

/// Gives fields of local allocations SSA values, including loop parameters.
/// [blocks] are reachable and in reverse postorder.
List<HirBlock> replaceLocalObjects(List<HirBlock> blocks) {
  final local = {
    for (final block in blocks)
      for (final made in block.instructions.whereType<HirNew>())
        if (made.target.weakness == null) made,
  };
  if (local.isEmpty) return blocks;
  final slots = <HirNew, Set<_Slot>>{};
  for (final block in blocks) {
    for (final instruction in block.instructions) {
      switch (instruction) {
        case HirLoad(:final field, object: final HirNew object):
          if (field.isWeak) local.remove(object);
          (slots[object] ??= {}).add((object, field));
        case HirStore(:final field, object: final HirNew object, :final value):
          if (field.isWeak) local.remove(object);
          local.remove(value);
        default:
          local.removeAll(instruction.inputs);
      }
    }
    final end = block.terminator!;
    local.removeAll(end.inputs);
    for (final edge in end.edges) {
      local.removeAll(edge.arguments);
    }
  }
  if (local.isEmpty) return blocks;
  final state = _Fields(blocks, local, slots);
  return state.copy();
}

final class _Fields(
  final List<HirBlock> _blocks,
  final Set<HirNew> _local,
  final Map<HirNew, Set<_Slot>> _slots,
) {
  final _live = <HirBlock, Set<_Slot>>{};
  final _incoming = <HirBlock, int>{};
  final _copies = <HirBlock, HirBlock>{};
  final _values = <HirValue, HirValue>{};
  final _entries = <HirBlock, Map<_Slot, HirValue>>{};

  /// A field is live if some path reads it before the next store or allocation.
  Set<_Slot> _before(HirBlock block, {bool checkInitial = false}) {
    final live = {
      for (final edge in block.terminator!.edges) ...?_live[edge.target],
    };
    for (final op in block.instructions.reversed) {
      switch (op) {
        case HirLoad(:final field, object: final HirNew made)
            when _local.contains(made):
          live.add((made, field));
        case HirStore(:final field, object: final HirNew made):
          live.remove((made, field));
        case HirNew():
          for (final slot in _slots[op] ?? const <_Slot>{}) {
            // References start null; numbers have no value before a store.
            if (live.remove(slot) &&
                checkInitial &&
                slot.$2.type != .reference) {
              _local.remove(op);
            }
          }
        default:
          break;
      }
    }
    return live;
  }

  List<HirBlock> copy() {
    bool changed;
    do {
      changed = false;
      for (final block in _blocks.reversed) {
        final before = _before(block);
        if (before.length != (_live[block]?.length ?? 0)) {
          _live[block] = before;
          changed = true;
        }
      }
    } while (changed);
    for (final block in _blocks) {
      _before(block, checkInitial: true);
      for (final edge in block.terminator!.edges) {
        _incoming.update(edge.target, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    if (_local.isEmpty) return _blocks;
    for (final block in _blocks) {
      final added = _live[block] ?? {};
      added.removeWhere((slot) => !_local.contains(slot.$1));
      final join = (_incoming[block] ?? 0) > 1;
      final copy = _copies[block] = HirBlock([
        for (final p in block.parameters) p.type,
        if (join)
          for (final slot in added) slot.$2.type,
      ]);
      var i = 0;
      for (final p in block.parameters) {
        _values[p] = copy.parameters[i++];
      }
      if (join) {
        _entries[block] = {
          for (final slot in added) slot: copy.parameters[i++],
        };
      }
    }
    for (final block in _blocks) {
      _copyBlock(block);
    }
    return [for (final block in _blocks) _copies[block]!];
  }

  HirValue _of(HirValue value) => _values[value]!;

  void _copyBlock(HirBlock block) {
    final copy = _copies[block]!;
    final locals = _entries[block] ?? {};
    HirValue read(_Slot slot) => locals[slot] ??= copy.add(HirNull());
    for (final op in block.instructions) {
      switch (op) {
        case HirNew() when _local.contains(op):
          _slots[op]?.forEach(locals.remove);
        case HirLoad(:final field, object: final HirNew made)
            when _local.contains(made):
          _values[op] = read((made, field));
        case HirStore(:final field, object: final HirNew made, :final value)
            when _local.contains(made):
          locals[(made, field)] = _of(value);
        default:
          _values[op] = copy.add(copyInstruction(op, _of));
      }
    }
    Iterable<HirValue> trailing(HirEdge edge) {
      final live = _live[edge.target] ?? const <_Slot>{};
      if (_incoming[edge.target]! > 1) {
        return [for (final slot in live) read(slot)];
      }
      _entries[edge.target] = {for (final slot in live) slot: read(slot)};
      return const [];
    }

    copy.end(
      copyTerminator(
        block.terminator!,
        _of,
        (b) => _copies[b]!,
        trailing: trailing,
      ),
    );
  }
}
