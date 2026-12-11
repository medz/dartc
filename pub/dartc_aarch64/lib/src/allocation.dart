import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';

import 'encoding.dart' show d0;

/// Where a value is kept for all of its life: a register, or a slot of the
/// frame.
extension type const Location._(int _code) {
  const factory inRegister(int number) = Location._;
  factory inSlot(int index) => Location._(-1 - index);

  bool get isRegister => _code >= 0;
  int get register => _code;
  int get slot => -1 - _code;
}

/// Registers that a call may change. x8 and x16 to x18 are left out: x16 and
/// x17 are scratch here and x18 belongs to the platform.
const _volatile = [0, 1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14, 15];

/// Registers that a call keeps. x28 is kept as well, by not using it.
const _preserved = [19, 20, 21, 22, 23, 24, 25, 26, 27];

// d8 through d15 preserve their low 64 bits. d31 is scratch for spills.
final _preservedDoubles = [for (var i = 8; i < 16; i++) d0 + i];
final _volatileDoubles = [
  for (var i = 0; i < 31; i++)
    if (i < 8 || i >= 16) d0 + i,
];
final _wordRegisters = [..._volatile, ..._preserved];
final _doubleRegisters = [..._volatileDoubles, ..._preservedDoubles];

/// AAPCS64 assigns integer and floating-point arguments independently.
Iterable<(ValueId, int)> argumentRegisters(
  List<ValueId> arguments,
  CallSignature signature,
) sync* {
  var word = 0, floating = d0;
  for (final (i, argument) in arguments.indexed) {
    // AAPCS64 reserves x8 for the caller's indirect result area.
    final register = signature.recordResult != 0 && i == arguments.length - 1
        ? 8
        : signature.doubles.contains(i)
        ? floating++
        : word++;
    yield (argument, register);
  }
}

int resultRegister(CallSignature signature) => signature.returnsDouble ? d0 : 0;

/// Where each value of [function] is kept. Constants are made where they are
/// used, and a comparison used only by the next selection or branch is made
/// there, so neither has a place.
final class Allocation(final LirFunction function) {
  final constants = <ValueId, int>{};
  final comparisons = <ValueId, WordOp>{};
  final locations = <ValueId, Location>{};
  late final doubles = {
    for (final i in function.signature.doubles) function.parameters[i],
  };

  /// Calls whose result is returned directly from the same block.
  final tailCalls = <ValueId>{};

  /// Values that hold a heap reference or null.
  final references = <ValueId>{};

  /// Data addresses used only as the base of loads and stores whose offsets
  /// can take the address's low twelve bits, at most 4088 since data is
  /// aligned to words. They hold only the page.
  final pageBases = <ValueId>{};

  /// The slots holding references across each call that can collect.
  final safepoints = <ValueId, List<int>>{};

  /// The preserved registers that the function uses.
  final saved = <int>[];
  var slots = 0;
  final buffers = <ValueId, int>{};
  var bufferBytes = 0;
  bool get calls => _callPositions.isNotEmpty;

  final _uses = <ValueId, int>{};
  final _start = <BlockId, int>{}, _end = <BlockId, int>{};
  final _intervals = <ValueId, (int, int)>{};
  final _callPositions = <int>[];
  final _collections = <ValueId, int>{};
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
        if (op is StackSpace && uses(id) != 0) {
          buffers[id] = bufferBytes;
          bufferBytes += (op.bytes + 7) & -8;
        }
      }
    }
    // A callee can read storage borrowed from this frame until it returns.
    if (buffers.isNotEmpty) tailCalls.clear();
    _pages();
    _references();
    _live();
    _hint();
    _scan();
    _mapSafepoints();
  }

  /// A block parameter holds a reference when any edge supplies one.
  void _references() {
    references.addAll([
      for (final i in function.signature.references) function.parameters[i],
    ]);
    final parameters = {
      for (final block in function.blocks) block.id: block.parameters,
    };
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
              references.add(parameters[edge.block]![i]);
            }
          }
        }
      }
      changed = references.length != before;
    }
  }

  void _pages() {
    // An object file's linker adds the offset to the symbol's low bits
    // without carrying, so the access stays within one page.
    bool fits(int offset, AccessWidth width) =>
        offset >= 0 &&
        offset % width.bytes == 0 &&
        offset + width.bytes <= 4096 &&
        offset + 4088 <= 4095 * width.bytes;
    final unfit = <ValueId>{};
    for (final block in function.blocks) {
      for (final (id, op) in block.definitions) {
        if (op is DataAddress && !op.pageStart) pageBases.add(id);
        final base = switch (op) {
          LoadWord(:final address, :final width, :final offset)
              when fits(offset, width) =>
            address,
          LoadReference(:final address, :final offset)
              when fits(offset, .word) =>
            address,
          StoreWord(:final address, :final value, :final width, :final offset)
              when value != address && fits(offset, width) =>
            address,
          _ => null,
        };
        unfit.addAll(operandsOf(op).where((v) => v != base));
      }
      unfit.addAll([
        ...switch (block.end) {
          Return(:final value) => [value],
          Branch(:final condition) => [condition],
          Jump() => const <ValueId>[],
        },
        for (final edge in block.end.edges) ...edge.arguments,
      ]);
    }
    pageBases.removeAll(unfit);
  }

  /// Records the references live after each collecting call. Intervals
  /// cover blocks where a value was never defined, so this walks each block
  /// back from what its successors need instead.
  void _mapSafepoints() {
    for (final block in function.blocks) {
      final live = {
        for (final edge in block.end.edges) ..._liveIn[edge.block]!,
        ..._transferReads(block.end),
      };
      for (final (id, operation) in block.definitions.reversed) {
        live.remove(id);
        if (_collections.containsKey(id)) {
          final slots = [
            for (final value in live)
              if (references.contains(value)) locations[value]!.slot,
          ]..sort();
          if (slots.isNotEmpty) safepoints[id] = slots;
        }
        if (!comparisons.containsKey(id)) {
          live.addAll(operandsOf(operation).expand(_read));
        }
      }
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
          case ((final id, CallDirect()), Return(:final value))
          when id == value) {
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
        if (uses(parameter) > 0) _extend(parameter, _start[block.id]!);
      }
      for (final (id, operation) in block.definitions) {
        writes.add(id);
        if ((operation is CallDirect || operation is CallAddress) &&
            !tailCalls.contains(id)) {
          _callPositions.add(position);
          if (operation
              case CallDirect(collects: true) || CallAddress(collects: true)) {
            _collections[id] = position;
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

  /// Prefers the registers in which calls, returns and the entry want values,
  /// and gives the arguments of an edge the preference of its parameters.
  void _hint() {
    for (final (parameter, register) in argumentRegisters(
      function.parameters,
      function.signature,
    )) {
      _hints[parameter] = register;
    }
    final parameters = {
      for (final block in function.blocks) block.id: block.parameters,
    };
    for (final block in function.blocks) {
      for (final (id, operation) in block.definitions) {
        if (operation case CallDirect(:final arguments, :final signature)) {
          _hints[id] = resultRegister(signature);
          for (final (argument, register) in argumentRegisters(
            arguments,
            signature,
          )) {
            _hints.putIfAbsent(argument, () => register);
          }
        }
      }
      if (block.end case Return(:final value)) {
        _hints[value] = resultRegister(function.signature);
      }
    }
    for (final block in function.blocks.reversed) {
      for (final edge in block.end.edges) {
        for (final (i, argument) in edge.arguments.indexed) {
          final parameter = parameters[edge.block]![i];
          (_partners[argument] ??= []).add(parameter);
          (_partners[parameter] ??= []).add(argument);
          if (_hints[parameter] case final hint?) {
            _hints.putIfAbsent(argument, () => hint);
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
      final (start, end) = _intervals[value]!;
      active.removeWhere((other) => _intervals[other]!.$2 < start);
      final busy = {
        for (final other in active)
          if (locations[other]! case final at when at.isRegister) at.register,
      };
      final crosses = _callPositions.any((call) => start < call && call < end);
      // The collector finds references only in slots named by safepoints.
      if (references.contains(value) &&
          _collections.values.any((call) => start < call && call < end)) {
        locations[value] = .inSlot(_slotFor(value, active));
        active.add(value);
        continue;
      }
      final floating = doubles.contains(value);
      final preserved = floating ? _preservedDoubles : _preserved;
      final pool = crosses
          ? preserved
          : (floating ? _doubleRegisters : _wordRegisters);
      final hint = _hints[value];
      final register =
          hint != null && pool.contains(hint) && !busy.contains(hint)
          ? hint
          : pool.where((r) => !busy.contains(r)).firstOrNull;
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
}
