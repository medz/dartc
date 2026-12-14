import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';

/// Where a value is kept for all of its life: a register, or a slot of the
/// frame.
extension type const Location._(int _code) {
  const factory inRegister(int number) = Location._;
  factory inSlot(int index) => Location._(-1 - index);

  bool get isRegister => _code >= 0;
  int get register => _code;
  int get slot => -1 - _code;
}

/// Number the live word registers in the ABI's preserved bank. Slot
/// indices remain relative to the spill area until the frame is placed.
({List<int> slots, List<int> registers}) rootLocations(
  List<Location> live,
  List<int> preserved,
) {
  final slots = <int>[], bank = <int>[];
  for (final where in live) {
    if (where.isRegister) {
      final index = preserved.indexOf(where.register);
      assert(index >= 0);
      bank.add(index);
    } else {
      slots.add(where.slot);
    }
  }
  return (slots: slots..sort(), registers: bank..sort());
}

/// The owner calls the heap and the dispatcher separately. A dispatch
/// includes at most one synchronous scalar call at any point on this stack.
int ownerCallBound(int heap, int dispatch, Iterable<int> scalars) {
  var peak = dispatch > heap ? dispatch : heap;
  for (final bytes in scalars) {
    if (dispatch + bytes > peak) peak = dispatch + bytes;
  }
  return peak;
}

/// A frame record and at most one word per LIR value, for its spill or a
/// distinct saved register, plus storage borrowed by callees. Count
/// even tail transfers and frameless leaves as full calls for this bound.
int integerFrameBound(LirFunction function) {
  var bytes = 8 * function.valueLimit;
  var captures = false;
  for (final block in function.blocks) {
    for (final (_, op) in block.definitions) {
      if (op is StackSpace) bytes += (op.bytes + 7) & -8;
      if (op is CallDirect && (op.capture?.isNotEmpty ?? true)) captures = true;
    }
  }
  // Captured words can be live in the caller alone. The map has
  // sixteen save codes, one per preserved word register.
  if (captures) bytes += 16 * 8;
  return 16 + ((bytes + 15) & -16);
}

/// A tighter bound for word-only runtime functions with many blocks.
/// Only values read outside their defining block can span a block
/// boundary. The scan reuses a spill slot unless all slots are live at
/// once. Count those values, every value of the largest block and the
/// entire preserved bank, including any words captured for a stack walk.
int wordServiceFrameBound(LirFunction body) {
  final across = <ValueId>{};
  var largest = 0, buffers = 0;
  for (final block in body.blocks) {
    final local = {
      ...block.parameters,
      for (final d in block.definitions) d.$1,
    };
    if (local.length > largest) largest = local.length;
    void read(ValueId id) {
      if (!local.contains(id)) across.add(id);
    }

    for (final (_, op) in block.definitions) {
      if (op is StackSpace) buffers += (op.bytes + 7) & -8;
      operandsOf(op).forEach(read);
    }
    if (block.end case Branch(:final condition)) read(condition);
    if (block.end case Return(:final value)) read(value);
    for (final edge in block.end.edges) {
      edge.arguments.forEach(read);
    }
  }
  final bytes = (largest + across.length + 16) * 8 + buffers;
  final bound = 16 + ((bytes + 15) & -16);
  final all = integerFrameBound(body);
  return bound < all ? bound : all;
}

/// Stack bounds for an acyclic group of native services. A direct call
/// outside the group enters the system. [indirectBytes] is the most any
/// indirect call can add before entering the separately counted Dart code.
Map<Declaration, int> callFrameBounds(
  Iterable<LirFunction> services, {
  required int indirectBytes,
  int Function(LirFunction) frameBytes = integerFrameBound,
}) {
  final bodies = {for (final body in services) body.declaration: body};
  final bounds = <Declaration, int>{};
  int depth(LirFunction body) {
    if (bounds[body.declaration] case final bytes?) return bytes;
    var peak = 0;
    for (final block in body.blocks) {
      for (final (_, op) in block.definitions) {
        final nested = switch (op) {
          CallDirect(:final target) when bodies.containsKey(target) => depth(
            bodies[target]!,
          ),
          CallAddress() => indirectBytes,
          _ => 0,
        };
        if (nested > peak) peak = nested;
      }
    }
    return bounds[body.declaration] = frameBytes(body) + peak;
  }

  bodies.values.forEach(depth);
  return bounds;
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
}) {
  late final blockParameters = {
    for (final block in function.blocks) block.id: block.parameters,
  };
  final constants = <ValueId, int>{};
  final comparisons = <ValueId, WordOp>{};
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
    return [
      for (final b in blocks)
        if (!after(b) && b.id != earlyExit && !moved.contains(b)) ...[
          ?before[b.id],
          b,
        ],
      for (final b in blocks)
        if (after(b) && b.id != earlyExit) b,
      if (earlyExit != null) blocks.firstWhere((b) => b.id == earlyExit),
    ];
  }

  /// Calls that can return directly in the caller's result register.
  final tailCalls = <ValueId>{};

  /// Values that hold a heap reference or null.
  final references = <ValueId>{};

  /// References live across a collecting call, in slots and preserved words.
  final safepoints = <ValueId, ({List<int> slots, List<int> registers})>{};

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
  late final _liveIn = <BlockId, Set<ValueId>>{
    for (final block in function.blocks) block.id: {},
  };
  final _hints = <ValueId, int>{};

  /// The values passed to or from each value along edges.
  final _partners = <ValueId, List<ValueId>>{};

  this {
    _count();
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
            LoadReference() => true,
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
        if (!comparisons.containsKey(id)) {
          live.addAll(operandsOf(operation).expand(_read));
        }
      }
    }
    return roots;
  }

  void _mapSafepoints(Map<ValueId, List<ValueId>> roots) {
    for (final MapEntry(key: id, value: values) in roots.entries) {
      safepoints[id] = rootLocations([
        for (final value in values) locations[value]!,
      ], registers.preserved);
    }
  }

  /// How often [value] is used.
  int uses(ValueId value) => _uses[value] ?? 0;

  /// The values that using [value] reads from places.
  Iterable<ValueId> _read(ValueId value) {
    if (constants.containsKey(value)) return const [];
    if (comparisons[value]
        case SignedLessI64(:final left, :final right) ||
            EqualI64(:final left, :final right)) {
      return [..._read(left), ..._read(right)];
    }
    return [value];
  }

  void _count() {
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
        if (operation
            case SqrtF64() ||
                SignedI64ToF64() ||
                CallDirect(signature: CallSignature(returnsDouble: true))) {
          doubles.add(id);
        }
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
        if ((operation is SignedLessI64 || operation is EqualI64) &&
            uses(id) == 1 &&
            tested.contains(id)) {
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
    final used = <BlockId, Set<ValueId>>{}, defined = <BlockId, Set<ValueId>>{};
    for (final block in function.blocks) {
      final reads = used[block.id] = {}, writes = defined[block.id] = {};
      _start[block.id] = position++;
      for (final parameter in block.parameters) {
        writes.add(parameter);
        _origin[parameter] = block.id;
        if (uses(parameter) > 0) _extend(parameter, _start[block.id]!);
      }
      for (final (id, operation) in block.definitions) {
        writes.add(id);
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
        if (!comparisons.containsKey(id)) {
          for (final value in operandsOf(operation).expand(_read)) {
            reads.add(value);
            _extend(value, position);
          }
        }
        if (uses(id) > 0 && !constants.containsKey(id)) {
          _extend(id, position + 1);
        }
        position += 2;
      }
      for (final value in _transferReads(block.end)) {
        reads.add(value);
        _extend(value, position);
      }
      _end[block.id] = position++;
    }
    final liveIn = _liveIn;
    for (var changed = true; changed;) {
      changed = false;
      for (final block in function.blocks.reversed) {
        final out = {
          for (final edge in block.end.edges) ...liveIn[edge.block]!,
        };
        final live = {
          ...used[block.id]!.difference(defined[block.id]!),
          ...out.difference(defined[block.id]!),
        };
        for (final value in out) {
          _extend(value, _end[block.id]!);
        }
        if (live.length != liveIn[block.id]!.length) {
          liveIn[block.id] = live;
          changed = true;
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
          if (_hints[parameter] case final hint?) {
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
      // An interval confined to a block can reuse the register of a value
      // that bypasses the block. That value can neither be defined here
      // nor be live on entry, even if its interval spans the whole block.
      final block = _origin[value]!;
      final local = _start[block]! <= start && end <= _end[block]!;
      final busy = {
        for (final other in active)
          if (!local ||
              _origin[other] == block ||
              _liveIn[block]!.contains(other))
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
    return pool.where((r) => !busy.contains(r)).firstOrNull;
  }
}
