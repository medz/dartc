part of '../allocation.dart';

/// Exchanges registers after the scan, which gives each value a place before
/// it knows those of later ones. A value that takes another register gives its
/// own to the values that had that one and are needed at the same time, and
/// these push on others in turn. All of them change at once, if that saves
/// more moves than it adds.
final class _Exchange(final RegisterAllocation _plan) {
  /// The moves that go away when two values share a register, and those that
  /// go away when a value is in a certain one.
  late final _pairs = ValueTable<List<(ValueId, int)>>(_limit);
  late final _fixed = ValueTable<List<(int, int)>>(_limit);
  final _holders = <int, _Holders>{};

  /// The values with such moves, in the order in which they were found.
  final _paired = <ValueId>[], _placed = <ValueId>[];

  int get _limit => _plan.function.valueLimit;
  ValueTable<Location> get _locations => _plan.locations;
  RegisterFile get _registers => _plan.registers;

  /// Exchanges until nothing saves a move, and returns the registers in use.
  /// Every exchange lowers the number of moves, so there is a last one.
  Set<int> run() {
    for (var i = 0; i < _plan._first.length; i++) {
      final value = ValueId(i);
      if (_plan._first[i] < 0) continue;
      if (_registerOf(value) case final r?) _holdersOf(r).add(value);
    }
    _collect();
    // Values can be added while the walk goes on, but wait just once.
    final pending = <ValueId>[], waits = Uint8List(_limit);
    void add(ValueId v) {
      if (waits[v.index] == 0) pending.add(v);
      waits[v.index] = 1;
    }

    _paired.forEach(add);
    _placed.forEach(add);
    for (var i = 0; i < pending.length; i++) {
      final value = pending[i];
      waits[value.index] = 0;
      for (final v in _improve(value)) {
        add(v);
        for (final (other, _) in _pairs[v] ?? const <(ValueId, int)>[]) {
          add(other);
        }
      }
    }
    return {
      for (final MapEntry(:key, :value) in _holders.entries)
        if (value.count > 0) key,
    };
  }

  _Holders _holdersOf(int register) => _holders[register] ??= _Holders(_plan);

  /// The address of the isolate stays where it is, as nothing writes it to
  /// another register.
  int? _registerOf(ValueId value) => switch (_locations[value]) {
    final at? when at.isRegister && at.register != _plan._isolateBase =>
      at.register,
    _ => null,
  };

  void _collect() {
    final function = _plan.function;
    _pass(function.parameters, _plan.incoming, 2);
    for (final block in function.blocks) {
      final depth = _plan._dominators.around(block.id).length;
      final moves = block.cold ? 1 : 2 << 4 * min(depth, 8);
      for (final (id, op) in block.definitions) {
        final written = _registers.overwritten(op);
        if (_plan._inMemory.isEmpty ? null : _besideMemory(op)
            case final other?) {
          _pair(id, other, moves);
        } else {
          for (final value in written) {
            _pair(id, value, moves);
          }
        }
        if (_plan._avoided[id] case final value?) _pair(id, value, -moves);
        if (op
            case CallDirect(:final arguments, :final signature) ||
                CallAddress(:final arguments, abi: final signature?)) {
          _pass(
            arguments,
            _registers.arguments(arguments.length, signature),
            moves,
          );
          if (_plan.tailCalls.contains(id)) continue;
          for (final (i, at) in _registers.results(signature).indexed) {
            if (_plan.laneOf(id, i) case final lane?) {
              _pass([lane], [at], moves);
            }
          }
        }
      }
      if (block.end case Return(:final inputs, :final value)
          when !_plan.tailCalls.contains(value)) {
        _pass(inputs, _registers.results(function.signature), moves);
      }
      for (final edge in block.end.edges) {
        final parameters = _plan.blockParameters[edge.block]!;
        for (final (i, argument) in edge.arguments.indexed) {
          _pair(parameters[i], argument, moves);
        }
      }
    }
  }

  /// The operand of [op] whose register the result takes, if the other one is
  /// read where it is.
  ValueId? _besideMemory(WordOp op) {
    final inputs = op.inputs;
    return _plan._inMemory[inputs.firstOrNull] ??
        _plan._inMemory[inputs.elementAtOrNull(1)];
  }

  void _pair(ValueId a, ValueId b, int moves) {
    if (a == b || _registerOf(a) == null || _registerOf(b) == null) return;
    _add(a, b, moves);
    _add(b, a, moves);
  }

  void _add(ValueId value, ValueId other, int moves) {
    if (_pairs[value] case final pairs?) {
      pairs.add((other, moves));
    } else {
      _paired.add(value);
      _pairs[value] = [(other, moves)];
    }
  }

  void _pass(List<ValueId> values, List<Location> places, int moves) {
    for (final (i, at) in places.indexed) {
      if (at.isRegister && _registerOf(values[i]) != null) {
        final value = values[i];
        if (!_fixed.containsKey(value)) _placed.add(value);
        (_fixed[value] ??= []).add((at.register, moves));
      }
    }
  }

  /// Moves [value] to the register that saves most, and returns all values
  /// that got another one.
  Set<ValueId> _improve(ValueId value) {
    final from = _registerOf(value)!;
    final wanted = {
      for (final (other, _) in _pairs[value] ?? const <(ValueId, int)>[])
        _registerOf(other)!,
      for (final (register, _) in _fixed[value] ?? const <(int, int)>[])
        register,
    }..remove(from);
    var best = const <ValueId>{}, most = 0, to = from;
    for (final register in wanted) {
      final group = _group(value, from, register);
      if (group == null) continue;
      final saved = _saved(group, from, register);
      if (saved > most) (best, most, to) = (group, saved, register);
    }
    for (final v in best) {
      final old = _registerOf(v)!, next = old == from ? to : from;
      _holdersOf(old).remove(v);
      _holdersOf(next).add(v);
      _locations[v] = .inRegister(next);
      if (_plan._losses(v, next) == 0) _plan._shelves.remove(v);
    }
    return best;
  }

  /// The values that must change between [from] and [to] when [value] does, or
  /// null if one of them cannot.
  Set<ValueId>? _group(ValueId value, int from, int to) {
    final group = {value}, pending = [value];
    while (pending.isNotEmpty) {
      final v = pending.removeLast();
      final next = _registerOf(v) == from ? to : from;
      if (!_fits(v, next)) return null;
      _holdersOf(next).meeting(v, (other) {
        if (!group.contains(other) && _plan._meet(v, other)) {
          group.add(other);
          pending.add(other);
        }
      });
    }
    return group;
  }

  /// Whether [value] can be in [register] without more stores and loads.
  bool _fits(ValueId value, int register) {
    if (!_plan._poolOf(value).contains(register) ||
        _plan._divided(value).contains(register)) {
      return false;
    }
    if (_registers.preserves(register)) {
      return _plan.saved.contains(register) && !_plan.wide.contains(value);
    }
    return _plan._losses(value, register) <=
        _plan._losses(value, _registerOf(value)!);
  }

  int _saved(Set<ValueId> group, int from, int to) {
    var saved = 0;
    for (final v in group) {
      final old = _registerOf(v)!, next = old == from ? to : from;
      for (final (other, moves) in _pairs[v] ?? const <(ValueId, int)>[]) {
        if (group.contains(other)) continue;
        final at = _registerOf(other);
        if (at == next) saved += moves;
        if (at == old) saved -= moves;
      }
      for (final (at, moves) in _fixed[v] ?? const <(int, int)>[]) {
        if (at == next) saved += moves;
        if (at == old) saved -= moves;
      }
    }
    return saved;
  }
}

/// The values in one register, by the stretches of the function that lie
/// between their first and last places.
final class _Holders(final RegisterAllocation _plan) {
  final _stretches = <List<ValueId>>[];
  var count = 0;

  static int _stretch(int position) => position >> 7;

  void add(ValueId v) {
    count++;
    final last = _stretch(_plan._last[v.index]);
    while (_stretches.length <= last) {
      _stretches.add([]);
    }
    for (var i = _stretch(_plan._first[v.index]); i <= last; i++) {
      _stretches[i].add(v);
    }
  }

  void remove(ValueId v) {
    count--;
    final last = _stretch(_plan._last[v.index]);
    for (var i = _stretch(_plan._first[v.index]); i <= last; i++) {
      _stretches[i].remove(v);
    }
  }

  /// Calls [found] for those whose places overlap with those of [v]. One that
  /// is in several stretches counts in the first of them.
  void meeting(ValueId v, void Function(ValueId) found) {
    final start = _plan._first[v.index], end = _plan._last[v.index];
    final from = _stretch(start), to = _stretch(end);
    for (var i = from; i <= to && i < _stretches.length; i++) {
      for (final other in _stretches[i]) {
        final first = _plan._first[other.index];
        if (first <= end &&
            start <= _plan._last[other.index] &&
            (i == from || _stretch(first) == i)) {
          found(other);
        }
      }
    }
  }
}
