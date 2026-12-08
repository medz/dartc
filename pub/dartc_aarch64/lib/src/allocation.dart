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

/// Registers that a call may change. x8 and x16 to x18 are left out: x16 and
/// x17 are scratch here and x18 belongs to the platform.
const _volatile = [0, 1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 13, 14, 15];

/// Registers that a call keeps. x28 is kept as well, by not using it.
const preserved = [19, 20, 21, 22, 23, 24, 25, 26, 27];

/// The operands of [operation], in order.
List<int> operandsOf(WordOp operation) => switch (operation) {
  ConstI64() || StackSpace() || DataAddress() || IsolateAddress() => const [],
  CopyI64(:final value) ||
  ZeroExtendI32(:final value) ||
  SignExtendI32(:final value) ||
  IsZeroI64(:final value) => [value],
  AddI64(:final left, :final right) ||
  SubI64(:final left, :final right) ||
  UnsignedDivideI64(:final left, :final right) ||
  SignedLessI64(:final left, :final right) => [left, right],
  SubProductI64(:final from, :final left, :final right) => [from, left, right],
  LoadWord(:final address) || LoadAcquireWord(:final address) => [address],
  StoreWord(:final address, :final value) => [address, value],
  CallAddress(:final address, :final arguments) => [address, ...arguments],
  SelectI64(:final condition, :final ifTrue, :final ifFalse) => [
    condition,
    ifTrue,
    ifFalse,
  ],
  CallI64(:final arguments) => arguments,
};

/// Where each value of [function] is kept. Constants are made where they are
/// used, and a comparison used only by the next selection or branch is made
/// there, so neither has a place.
final class Allocation(final LirFunction function) {
  final constants = <int, int>{};
  final comparisons = <int, SignedLessI64>{};
  final locations = <int, Location>{};

  /// Calls whose result is returned directly from the same block.
  final tailCalls = <int>{};

  /// The preserved registers that the function uses.
  final saved = <int>[];
  var slots = 0;
  final buffers = <int, int>{};
  var bufferBytes = 0;
  bool get calls => _callPositions.isNotEmpty;

  final _uses = <int, int>{};
  final _start = <int, int>{}, _end = <int, int>{};
  final _intervals = <int, (int, int)>{};
  final _callPositions = <int>[];
  final _hints = <int, int>{};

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
    _live();
    _hint();
    _scan();
  }

  /// How often [value] is used.
  int uses(int value) => _uses[value] ?? 0;

  /// The values that using [value] reads from places.
  Iterable<int> _read(int value) {
    if (constants.containsKey(value)) return const [];
    if (comparisons[value] case SignedLessI64(:final left, :final right)) {
      return [..._read(left), ..._read(right)];
    }
    return [value];
  }

  void _count() {
    void use(int value) => _uses[value] = uses(value) + 1;
    for (final block in function.blocks) {
      if ((block.definitions.lastOrNull, block.end)
          case ((final id, CallI64()), Return(:final value)) when id == value) {
        tailCalls.add(id);
      }
      for (final (_, operation) in block.definitions) {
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
    for (final block in function.blocks) {
      for (final (i, (id, operation)) in block.definitions.indexed) {
        if (operation case ConstI64(:final bits)) constants[id] = bits;
        if (operation is SignedLessI64 && uses(id) == 1) {
          final next = block.definitions.elementAtOrNull(i + 1)?.$2;
          final isLast = i == block.definitions.length - 1;
          if (next case SelectI64(:final condition) when condition == id) {
            comparisons[id] = operation;
          } else if (block.end case Branch(:final condition)
              when isLast && condition == id) {
            comparisons[id] = operation;
          }
        }
      }
    }
  }

  void _extend(int value, int position) {
    final (start, end) = _intervals[value] ?? (position, position);
    _intervals[value] = (
      position < start ? position : start,
      position > end ? position : end,
    );
  }

  /// Numbers each point of the function and finds where each value is live.
  void _live() {
    var position = 0;
    final used = <int, Set<int>>{}, defined = <int, Set<int>>{};
    for (final block in function.blocks) {
      final reads = used[block.id] = {}, writes = defined[block.id] = {};
      _start[block.id] = position++;
      for (final parameter in block.parameters) {
        writes.add(parameter);
        if (uses(parameter) > 0) _extend(parameter, _start[block.id]!);
      }
      for (final (id, operation) in block.definitions) {
        writes.add(id);
        if ((operation is CallI64 || operation is CallAddress) &&
            !tailCalls.contains(id)) {
          _callPositions.add(position);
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
    final liveIn = <int, Set<int>>{
      for (final block in function.blocks) block.id: {},
    };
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

  Iterable<int> _transferReads(Transfer end) => [
    ...switch (end) {
      Return(:final value) => _read(value),
      Branch(:final condition) => _read(condition),
      Jump() => const <int>[],
    },
    for (final edge in end.edges) ...edge.arguments.expand(_read),
  ];

  /// Prefers the registers in which calls, returns and the entry want values,
  /// and gives the arguments of an edge the preference of its parameters.
  void _hint() {
    for (final (i, parameter) in function.parameters.indexed) {
      if (i < 8) _hints[parameter] = i;
    }
    final parameters = {
      for (final block in function.blocks) block.id: block.parameters,
    };
    for (final block in function.blocks) {
      for (final (id, operation) in block.definitions) {
        if (operation case CallI64(:final arguments)) {
          _hints[id] = 0;
          for (final (i, argument) in arguments.indexed) {
            _hints.putIfAbsent(argument, () => i);
          }
        }
      }
      if (block.end case Return(:final value)) _hints[value] = 0;
    }
    for (final block in function.blocks.reversed) {
      for (final edge in block.end.edges) {
        for (final (i, argument) in edge.arguments.indexed) {
          final parameter = parameters[edge.block]![i];
          if (_hints[parameter] case final hint?) {
            _hints.putIfAbsent(argument, () => hint);
          }
        }
      }
    }
  }

  /// Gives each live value a register for its whole interval, or a slot.
  /// Values live across a call get a preserved register.
  void _scan() {
    final order = _intervals.keys.toList()
      ..sort((a, b) {
        final byStart = _intervals[a]!.$1.compareTo(_intervals[b]!.$1);
        return byStart != 0 ? byStart : a.compareTo(b);
      });
    final active = <int>[];
    for (final value in order) {
      final (start, end) = _intervals[value]!;
      active.removeWhere((other) => _intervals[other]!.$2 < start);
      final busy = {
        for (final other in active)
          if (locations[other]! case final at when at.isRegister) at.register,
      };
      final crosses = _callPositions.any((call) => start < call && call < end);
      final pool = crosses ? preserved : [..._volatile, ...preserved];
      final register = [
        ?_hints[value],
        ...pool,
      ].where((r) => pool.contains(r) && !busy.contains(r)).firstOrNull;
      if (register == null) {
        locations[value] = .inSlot(slots++);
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
