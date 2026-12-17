import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_object/dartc_object.dart' show Safepoint;

part 'frame_bounds.dart';
part 'loop_order.dart';
part 'updates.dart';

/// Where a value is kept for all of its life: a register, or a slot of the
/// frame.
extension type const Location._(int _code) {
  const factory inRegister(int number) = Location._;
  factory inSlot(int index) => Location._(-1 - index);

  bool get isRegister => _code >= 0;
  int get register => _code;
  int get slot => -1 - _code;
}

/// Order slots by their final distance from FP, whichever way the
/// spill area grows. Register indices follow the preserved bank.
final class ManagedFrame(
  final List<Safepoint> _points,
  final List<int> _bank,
  Map<int, int> saved,
  final int Function(int) _distance,
) {
  final Map<int, int> _saved = {
    for (final (i, reg) in _bank.indexed) i: ?saved[reg],
  };

  void safepoint(int pc, [List<Location> live = const []]) {
    List<int>? slots, registers;
    for (final at in live) {
      if (at.isRegister) {
        final index = _bank.indexOf(at.register);
        assert(index >= 0);
        (registers ??= []).add(index);
      } else {
        (slots ??= []).add(_distance(at.slot));
      }
    }
    slots?.sort();
    registers?.sort();
    _points.add(
      Safepoint(
        pc,
        slots ?? const [],
        registers: registers ?? const [],
        saved: _saved,
      ),
    );
  }
}

/// Physical registers available to the scan and the calling convention
/// used to prefer locations for arguments and results.
final class RegisterFile({
  required final List<int> words,
  required final List<int> doubles,
  required final List<int> preserved,
  required final List<int> preservedDoubles,
  required final Iterable<(ValueId, int)> Function(List<ValueId>, CallSignature)
  arguments,
  required final int Function(CallSignature) result,
});

/// Where each value of [function] is kept. Constants are made where they are
/// used, and a comparison used only by the next selection or branch is made
/// there, so neither has a place.
base class RegisterAllocation(
  final LirFunction function,
  final RegisterFile registers, {
  Map<String, int> isolated = const {},
  int? isolate,
  bool immediateCopies = false,
}) {
  late final blockParameters = {
    for (final block in function.blocks) block.id: block.parameters,
  };
  final constants = <ValueId, int>{};
  final comparisons = <ValueId, CompareI64>{};
  final locations = <ValueId, Location>{};
  late final doubles = {
    for (final i in function.signature.doubles) function.parameters[i],
  };

  /// Let a reference walk fall through to its test. A jump back to the
  /// test followed by a taken branch otherwise costs two transfers per link.
  /// Keep the entry and any exit served before its prologue in place.
  List<BasicBlock<WordOp>> layout({BlockId? earlyExit}) {
    final blocks = function.blocks;
    final walks = <BlockId, BasicBlock<WordOp>>{};
    final defaults = <BlockId>{};
    if (references.isNotEmpty) {
      // Let a non-null reference continue to its field read. A constant
      // default has no other work to do before its jump to the join.
      for (var i = 0; i + 2 < blocks.length; i++) {
        final next = blocks[i + 1], other = blocks[i + 2];
        if ((blocks[i].end, next.end, other.end)
            case (
              Branch(:final condition, :final yes, :final no),
              Jump(edge: final a),
              Jump(edge: final b),
            )
            when yes.block == next.id &&
                no.block == other.id &&
                a.block == b.block &&
                a.block != other.id &&
                !other.cold &&
                next.definitions.every((d) => d.$2 is ConstI64)) {
          if (comparisons[condition] case EqualI64(:final left, :final right)
              when references.contains(left) && constants[right] == 0) {
            defaults.add(next.id);
          }
        }
      }
      for (final b in blocks.skip(1)) {
        if (b.end case Jump(:final edge) || Branch(yes: final edge)
            when edge.block != b.id &&
                !b.cold &&
                b.id != earlyExit &&
                b.definitions.any((d) => d.$2 is LoadReference)) {
          walks[edge.block] = b;
        }
      }
    }
    final before = <BlockId, BasicBlock<WordOp>>{};
    final moved = <BasicBlock<WordOp>>{};
    for (final header in blocks.skip(1)) {
      final step = walks[header.id];
      if (step != null &&
          !before.containsKey(step.id) &&
          !moved.contains(header) &&
          !header.cold &&
          header.id != earlyExit &&
          header.end is Branch &&
          header.end.edges.any((e) => e.block == step.id)) {
        before[header.id] = step;
        moved.add(step);
      }
    }
    bool after(BasicBlock<WordOp> b) => b.cold || defaults.contains(b.id);
    return _loopOrder([
      for (final b in blocks)
        if (!after(b) && b.id != earlyExit && !moved.contains(b)) ...[
          ?before[b.id],
          b,
        ],
      for (final b in blocks)
        if (after(b) && b.id != earlyExit) b,
      if (earlyExit != null) blocks.firstWhere((b) => b.id == earlyExit),
    ]);
  }

  /// A single use immediately consumes an address. Use the two input
  /// registers directly. Neither scratch register is then needed for
  /// the address, even if the stored value comes from a spill slot.
  (int, int)? byteAddress((ValueId, WordOp) def, (ValueId, WordOp) next) {
    final (id, op) = def;
    if (op is! AddI64 || uses(id) != 1) return null;
    final address = switch (next.$2) {
      LoadWord(width: .byte, offset: 0, :final address)
          when uses(next.$1) != 0 =>
        address,
      StoreWord(width: .byte, offset: 0, :final address) => address,
      _ => null,
    };
    if (address != id) return null;
    final base = locations[op.left], index = locations[op.right];
    if (base == null ||
        !base.isRegister ||
        index == null ||
        !index.isRegister ||
        doubles.contains(op.left) ||
        doubles.contains(op.right)) {
      return null;
    }
    return (base.register, index.register);
  }

  /// Calls that can return directly in the caller's result register.
  final tailCalls = <ValueId>{};

  /// Values that hold a heap reference or null.
  final references = <ValueId>{};

  /// References live across a collecting call, in slots and preserved words.
  final safepoints = <ValueId, List<Location>>{};

  /// The preserved registers that the function uses.
  final saved = <int>[];
  var slots = 0;
  final buffers = <ValueId, int>{};
  var bufferBytes = 0;
  bool get calls => _calls.isNotEmpty;

  final _uses = <ValueId, int>{};
  final _start = <BlockId, int>{}, _end = <BlockId, int>{};
  final _origin = <ValueId, BlockId>{};
  final _intervals = <ValueId, (int, int)>{};
  final _calls = <ValueId>{};
  final _preserve = <ValueId>{};
  final _lastRead = <BlockId, Map<ValueId, int>>{};
  late final _liveIn = <BlockId, Set<ValueId>>{
    for (final block in function.blocks) block.id: {},
  };
  final _hints = <ValueId, int>{};

  /// The values passed to or from each value along edges.
  final _partners = <ValueId, List<ValueId>>{};

  this {
    _count(immediateCopies);
    for (final block in function.blocks) {
      for (final (id, op) in block.definitions) {
        if (op is DataAddress && isolated[op.symbol] == 0) {
          locations[id] = .inRegister(isolate!);
        }
        if (op is StackSpace && uses(id) != 0) {
          buffers[id] = bufferBytes;
          bufferBytes += (op.bytes + 7) & -8;
        }
      }
    }
    // A callee can read storage borrowed from this frame until it returns.
    if (buffers.isNotEmpty) tailCalls.clear();
    _references();
    _live();
    final roots = _liveAtCalls();
    _hint();
    _scan();
    _mapSafepoints(roots);
  }

  /// A block parameter holds a reference when any edge supplies one.
  void _references() {
    references.addAll([
      for (final i in function.signature.references) function.parameters[i],
    ]);
    for (var changed = true; changed;) {
      final before = references.length;
      for (final block in function.blocks) {
        for (final (id, operation) in block.definitions) {
          if (switch (operation) {
            LoadReference() || ObjectAddress() => true,
            CallDirect(:final signature) => signature.returnsReference,
            CopyI64(:final value) => references.contains(value),
            SelectI64(:final ifTrue, :final ifFalse) =>
              references.contains(ifTrue) || references.contains(ifFalse),
            _ => false,
          }) {
            references.add(id);
          }
        }
        for (final edge in block.end.edges) {
          for (final (i, argument) in edge.arguments.indexed) {
            if (references.contains(argument)) {
              references.add(blockParameters[edge.block]![i]);
            }
          }
        }
      }
      changed = references.length != before;
    }
  }

  /// The same backwards walk identifies words to preserve at every call
  /// and reference roots at collecting calls. An interval can span an
  /// unrelated branch in which the value is never live.
  Map<ValueId, List<ValueId>> _liveAtCalls() {
    final roots = <ValueId, List<ValueId>>{};
    if (!calls) return roots;
    for (final block in function.blocks) {
      final live = {
        for (final edge in block.end.edges) ..._liveIn[edge.block]!,
        ..._transferReads(block.end),
      };
      for (final (id, operation) in block.definitions.reversed) {
        live.remove(id);
        if (_calls.contains(id)) {
          _preserve.addAll(live);
          if (operation
              case CallDirect(collects: true) || CallAddress(collects: true)) {
            roots[id] = live.where(references.contains).toList();
          }
        }
        if (needed(id, operation)) {
          live.addAll(operandsOf(operation).expand(_read));
        }
      }
    }
    return roots;
  }

  void _mapSafepoints(Map<ValueId, List<ValueId>> roots) {
    for (final MapEntry(key: id, value: values) in roots.entries) {
      safepoints[id] = [for (final value in values) locations[value]!];
    }
  }

  /// How often [value] is used.
  int uses(ValueId value) => _uses[value] ?? 0;

  /// Whether this definition needs its operands here. Calls, writes and
  /// explicit keeps matter even when their result is unused. Constants
  /// and folded comparisons are evaluated at their uses.
  bool needed(ValueId id, WordOp op) =>
      op is CallDirect ||
      op is CallAddress ||
      op is StoreWord ||
      op is RetainReference ||
      uses(id) != 0 &&
          !constants.containsKey(id) &&
          !comparisons.containsKey(id);

  /// The values that using [value] reads from places.
  Iterable<ValueId> _read(ValueId value) {
    if (constants.containsKey(value)) return const [];
    if (comparisons[value] case CompareI64(:final left, :final right)) {
      return [..._read(left), ..._read(right)];
    }
    return [value];
  }

  void _count(bool immediateCopies) {
    void use(ValueId value) => _uses[value] = uses(value) + 1;
    for (final block in function.blocks) {
      if ((block.definitions.lastOrNull, block.end)
          case ((final id, CallDirect(:final signature)), Return(:final value))
          when id == value &&
              registers.result(signature) ==
                  registers.result(function.signature)) {
        tailCalls.add(id);
      }
      for (final (id, operation) in block.definitions) {
        if (_producesDouble(operation)) doubles.add(id);
        operandsOf(operation).forEach(use);
      }
      switch (block.end) {
        case Return(:final value):
          use(value);
        case Branch(:final condition):
          use(condition);
        case Jump():
          break;
      }
      for (final edge in block.end.edges) {
        edge.arguments.forEach(use);
      }
    }
    // A comparison used once, by a select or the branch of its block, is
    // made where it is used, with its operands live until then.
    for (final block in function.blocks) {
      final tested = {
        for (final (_, operation) in block.definitions)
          if (operation case SelectI64(:final condition)) condition,
        if (block.end case Branch(:final condition)) condition,
      };
      for (final (id, operation) in block.definitions) {
        if (operation case ConstI64(:final bits)) constants[id] = bits;
        // Some targets can store a literal directly or synthesize a
        // single-bit mask with the index alone.
        if (immediateCopies && operation is CopyI64) {
          if (constants[operation.value] case final bits?) constants[id] = bits;
        }
        if (operation is CompareI64 && uses(id) == 1 && tested.contains(id)) {
          comparisons[id] = operation;
        }
      }
    }
  }

  void _extend(ValueId value, int position) {
    final (start, end) = _intervals[value] ?? (position, position);
    _intervals[value] = (
      position < start ? position : start,
      position > end ? position : end,
    );
  }

  /// Numbers each point of the function and finds where each value is live.
  void _live() {
    var position = 0;
    for (final block in function.blocks) {
      final reads = _lastRead[block.id] = {};
      _start[block.id] = position++;
      for (final parameter in block.parameters) {
        _origin[parameter] = block.id;
        if (uses(parameter) > 0) _extend(parameter, _start[block.id]!);
      }
      for (final (id, operation) in block.definitions) {
        _origin[id] = block.id;
        if ((operation is CallDirect || operation is CallAddress) &&
            !tailCalls.contains(id)) {
          _calls.add(id);
          if (operation
              case CallDirect(collects: true) || CallAddress(collects: true)) {
            if (operation case CallDirect(:final capture)) {
              final bank = registers.preserved;
              for (final r
                  in capture == null ? bank : capture.map((i) => bank[i])) {
                if (!saved.contains(r)) saved.add(r);
              }
            }
          }
        }
        if (needed(id, operation)) {
          for (final value in operandsOf(operation).expand(_read)) {
            reads[value] = position;
            _extend(value, position);
          }
          if (uses(id) != 0) _extend(id, position + 1);
        }
        position += 2;
      }
      for (final value in _transferReads(block.end)) {
        reads[value] = position;
        _extend(value, position);
      }
      _end[block.id] = position++;
    }
    final liveIn = _liveIn;
    for (final block in function.blocks) {
      final id = block.id;
      liveIn[id]!.addAll(_lastRead[id]!.keys.where((v) => _origin[v] != id));
    }
    // Each pair (block, value) can enter a live set only once.
    for (var changed = true; changed;) {
      changed = false;
      for (final block in function.blocks.reversed) {
        final id = block.id, end = _end[block.id]!;
        for (final edge in block.end.edges) {
          for (final value in liveIn[edge.block]!) {
            if (_lastRead[id]![value] == end) continue;
            _lastRead[id]![value] = end;
            _extend(value, end);
            if (_origin[value] != id && liveIn[id]!.add(value)) {
              changed = true;
            }
          }
        }
      }
    }
    for (final block in function.blocks) {
      for (final value in liveIn[block.id]!) {
        _extend(value, _start[block.id]!);
      }
    }
  }

  Iterable<ValueId> _transferReads(Transfer end) => [
    ...switch (end) {
      Return(:final value) => _read(value),
      Branch(:final condition) => _read(condition),
      Jump() => const <ValueId>[],
    },
    for (final edge in end.edges) ...edge.arguments.expand(_read),
  ];

  /// Propagate ABI preferences to incoming arguments. A back edge can
  /// also give a loop parameter its register, saving a move per iteration.
  void _hint() {
    for (final (parameter, register) in registers.arguments(
      function.parameters,
      function.signature,
    )) {
      _hints[parameter] = register;
    }
    for (final block in function.blocks) {
      for (final (id, operation) in block.definitions) {
        if (operation case CallDirect(:final arguments, :final signature)) {
          _hints[id] = registers.result(signature);
          for (final (argument, register) in registers.arguments(
            arguments,
            signature,
          )) {
            _hints.putIfAbsent(argument, () => register);
          }
        }
      }
      if (block.end case Return(:final value)) {
        _hints[value] = registers.result(function.signature);
      }
    }
    for (final block in function.blocks.reversed) {
      for (final edge in block.end.edges) {
        for (final (i, argument) in edge.arguments.indexed) {
          final parameter = blockParameters[edge.block]![i];
          (_partners[argument] ??= []).add(parameter);
          (_partners[parameter] ??= []).add(argument);
          if (_hints[parameter] case final hint?
              when !_preserve.contains(parameter)) {
            _hints.putIfAbsent(argument, () => hint);
          } else if (_start[edge.block]! <= _start[block.id]!) {
            if (_hints[argument] case final hint?) _hints[parameter] = hint;
          }
        }
      }
    }
  }

  /// A slot no value in [active] holds: preferably one a value passed to or
  /// from [value] along an edge holds, which leaves the edge nothing to move.
  int _slotFor(ValueId value, List<ValueId> active) {
    final busy = {for (final other in active) ?_slotOf(other)};
    final partners = [
      for (final partner in _partners[value] ?? const <ValueId>[])
        ?_slotOf(partner),
    ];
    for (final slot in [...partners, for (var s = 0; s < slots; s++) s]) {
      if (!busy.contains(slot)) return slot;
    }
    return slots++;
  }

  /// The slot [value] lives in, if any.
  int? _slotOf(ValueId value) => switch (locations[value]) {
    final at? when !at.isRegister => at.slot,
    _ => null,
  };

  /// Gives each live value a register for its whole interval, or a slot.
  /// Values live across a call get a preserved register.
  void _scan() {
    final order = _intervals.keys.toList()
      ..sort((a, b) {
        final byStart = _intervals[a]!.$1.compareTo(_intervals[b]!.$1);
        return byStart != 0 ? byStart : a.index.compareTo(b.index);
      });
    final active = <ValueId>[];
    for (final value in order) {
      if (locations.containsKey(value)) continue;
      final (start, end) = _intervals[value]!;
      active.removeWhere((other) => _intervals[other]!.$2 < start);
      // Other arms can keep an incoming value live past this block.
      // A local definition may reuse it after the last read on this path.
      // Values flowing to a successor are live through the transfer.
      final block = _origin[value]!;
      final local = _start[block]! <= start && end <= _end[block]!;
      final busy = {
        for (final other in active)
          if (!local ||
              _origin[other] == block ||
              (_lastRead[block]![other] ?? -1) >= start)
            if (locations[other]! case final at when at.isRegister) at.register,
      };
      final crosses = _preserve.contains(value);
      final floating = doubles.contains(value);
      final preserved = floating
          ? registers.preservedDoubles
          : registers.preserved;
      final pool = crosses
          ? preserved
          : (floating ? registers.doubles : registers.words);
      final register = _registerFor(value, pool, busy);
      if (register == null) {
        locations[value] = .inSlot(_slotFor(value, active));
      } else {
        locations[value] = .inRegister(register);
        if (preserved.contains(register) && !saved.contains(register)) {
          saved.add(register);
        }
      }
      active.add(value);
    }
    saved.sort();
  }

  /// Prefer an ABI argument or result, then an assigned neighbour on an
  /// edge. Either choice saves a move only if the register is available.
  int? _registerFor(ValueId value, List<int> pool, Set<int> busy) {
    bool available(int r) => pool.contains(r) && !busy.contains(r);
    if (_hints[value] case final hint? when available(hint)) return hint;
    for (final partner in _partners[value] ?? const <ValueId>[]) {
      if (locations[partner] case final at?
          when at.isRegister && available(at.register)) {
        return at.register;
      }
    }
    // A single-use input can start in the preserved bank needed by its
    // successor. This is a preference, never a reason to spill.
    if (uses(value) == 1 &&
        (_partners[value]?.any(_preserve.contains) ?? false)) {
      for (final r in registers.preserved) {
        if (available(r)) return r;
      }
    }
    return pool.where((r) => !busy.contains(r)).firstOrNull;
  }
}
