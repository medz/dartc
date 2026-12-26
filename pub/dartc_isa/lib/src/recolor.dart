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
  final _holders = <int, List<ValueId>>{};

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
      if (_registerOf(value) case final r?) (_holders[r] ??= []).add(value);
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
        if (value.isNotEmpty) key,
    };
  }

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
        final other =
            _plan._inMemory[op.inputs.firstOrNull] ??
            _plan._inMemory[op.inputs.elementAtOrNull(1)];
        for (final value in other == null ? written : [other]) {
          _pair(id, value, moves);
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

  void _pair(ValueId a, ValueId b, int moves) {
    if (a == b || _registerOf(a) == null || _registerOf(b) == null) return;
    for (final (one, other) in [(a, b), (b, a)]) {
      if (!_pairs.containsKey(one)) _paired.add(one);
      (_pairs[one] ??= []).add((other, moves));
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
      _holders[old]!.remove(v);
      (_holders[next] ??= []).add(v);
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
      final start = _plan._first[v.index], end = _plan._last[v.index];
      for (final other in _holders[next] ?? const <ValueId>[]) {
        if (_plan._first[other.index] <= end &&
            start <= _plan._last[other.index] &&
            !group.contains(other) &&
            _plan._meet(v, other)) {
          group.add(other);
          pending.add(other);
        }
      }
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
