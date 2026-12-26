part of 'widen.dart';

/// Gives parts of long wide loops of the function with the symbol `owner` to
/// other threads. A thread pays for itself from `grain` bytes on that the loop
/// passes in one of its arrays. `fits` tells whether a part can run on the stack
/// of such a thread. A loop that only copies or fills is mostly short, and gives
/// parts only if `moves`.
final class LoopDivision(
  final int grain,
  final String Function(Declaration) _symbol,
  final bool Function(LirFunction) _fits, {
  required final String _owner,
  required final bool moves,
}) {
  /// What the threads run, each for one loop.
  final parts = <LirFunction>[];

  Declaration get _next =>
      Declaration(library: 'dartc:part', name: '$_owner.${parts.length}');
}

/// The trips that `first` and `end` bound in bytes, which go to `entry` unless
/// other threads share them.
typedef _Course = ({ValueId first, ValueId end, Edge entry});

extension on _Widening {
  /// Whether trips can run at the same time, and may be enough for two threads.
  /// None may ever reach what another one writes, and only one word comes out of
  /// a part, which is added up.
  bool _divides(LoopDivision division) {
    final most = _loop.most;
    if (most != null && most * _unit < 2 * division.grain) return false;
    if (_loop.sums.length > 1 || _loop.sums.any((s) => s.fold != .add)) {
      return false;
    }
    if (_loop.sums.isEmpty && !division.moves) {
      if (_trip.every((d) => _isMove(d.$2))) return false;
    }
    for (final (i, first) in _accesses.indexed) {
      for (final second in _accesses.skip(i + 1)) {
        final distance = second.place.plus(first.place, -1);
        if ((first.writes || second.writes) &&
            distance.isNumber &&
            !distance.isZero) {
          return false;
        }
      }
    }
    return true;
  }

  bool _isMove(WordOp op) => switch (op) {
    LoadLanes() || StoreLanes() || AddI64() || RetainReference() => true,
    _ => false,
  };

  /// The ways from the end of [out] into the wide loop and, if there is enough
  /// for two threads, around it with all of its trips done.
  (Transfer, List<BasicBlock<WordOp>>) _divide(
    LoopDivision division,
    List<(ValueId, WordOp)> out,
    _Course course,
    List<_Linear> distances,
    int shift,
  ) {
    final (:first, :end, :entry) = course;
    final (part, given) = _part(division);
    if (!division._fits(part)) return (Jump(entry), const []);
    division.parts.add(part);
    final alone = Edge(_names.block()), many = _names.block();
    final done = [
      BasicBlock<WordOp>(alone.block, const [], const [], Jump(entry)),
    ];
    final span = _add(out, SubI64(end, first));
    final few = _add(out, ConstI64(2 * division.grain));

    var (id, code) = (many, <(ValueId, WordOp)>[]);
    void go(ValueId condition, Edge yes, Edge no, BlockId next) {
      done.add(
        BasicBlock(id, const [], code, Branch(condition, yes, no), cold: true),
      );
      (id, code) = (next, []);
    }

    final size = 16 * _vectors, bits = size.bitLength - 1;
    ValueId number(int n) => _add(code, ConstI64(n));
    final trips = _add(
      code,
      ShiftRightI64(_add(code, AddI64(span, number(size - 1))), bits),
    );
    final bytes = _add(code, ShiftLeftI64(trips, number(bits)));
    // Both can be one place, or all of one lies before the other.
    for (final distance in distances) {
      final apart = _sum(distance, code);
      final differ = _names.block(), next = _names.block();
      final same = _add(code, EqualI64(apart, number(0)));
      go(same, Edge(next), Edge(differ), differ);
      final last = _add(code, AddI64(bytes, number(-1)));
      final from = _add(code, AddI64(apart, last));
      final reach = _add(code, AddI64(bytes, last));
      go(_add(code, UnsignedLessI64(from, reach)), alone, Edge(next), next);
    }

    final job = _job(code, division._symbol(part.declaration), trips, [
      for (final (_, base) in _bases) _add(code, AddI64(base, first)),
      ...given,
    ]);
    final grain = number(division.grain ~/ size);
    final call = CallDirect(divideTrips, [job, number(_bases.length), grain]);
    final after = _names.block();
    go(_add(code, call), Edge(after), alone, after);
    final reached = _add(code, AddI64(first, bytes));
    final on = {
      _loop.counter: shift == 0
          ? reached
          : _add(code, ShiftRightI64(reached, shift)),
      for (final sum in _loop.sums)
        sum.parameter: _add(
          code,
          AddI64(
            _loop.entered[sum.parameter]!,
            _add(code, LoadWord(job, .word, jobRecord.result)),
          ),
        ),
    };
    done.add(BasicBlock(id, const [], code, Jump(_goOn(on)), cold: true));
    return (
      Branch(_add(out, SignedLessI64(span, few)), alone, Edge(many)),
      done,
    );
  }

  /// The record from which [name] does [trips].
  ValueId _job(
    List<(ValueId, WordOp)> out,
    String name,
    ValueId trips,
    List<ValueId> arguments,
  ) {
    final job = _add(
      out,
      StackSpace(jobRecord.arguments + 8 * arguments.length),
    );
    void write(int at, ValueId value) =>
        _add(out, StoreWord(job, value, .word, at));
    write(jobRecord.action, _add(out, DataAddress(name)));
    write(jobRecord.count, trips);
    for (final (i, value) in arguments.indexed) {
      write(jobRecord.arguments + 8 * i, value);
    }
    return job;
  }

  /// The wide loop for the trips between two numbers, and what it gets from
  /// its record after the addresses.
  (LirFunction, List<ValueId>) _part(LoopDivision division) {
    final range = _names.value(), out = <(ValueId, WordOp)>[];
    final job = _add(out, LoadWord(range, .word, rangeRecord.job));
    ValueId argument(int i) =>
        _add(out, LoadWord(job, .word, jobRecord.arguments + 8 * i));
    final bases = {
      for (final (i, (_, base)) in _bases.indexed) base: argument(i),
    };
    final ahead = {for (final (id, op) in _ahead) id: op};
    final given = <ValueId>[];
    final known = {
      _counter,
      for (final p in _parts) p.part,
      for (final (id, _) in _trip) id,
    };
    void need(ValueId v) {
      if (!known.add(v)) return;
      final op = ahead[v] ?? _loop[v];
      if (op is ConstI64 || ahead.containsKey(v)) {
        for (final input in op!.inputs) {
          need(input);
        }
        out.add((v, op));
      } else {
        out.add((
          v,
          LoadWord(
            job,
            .word,
            jobRecord.arguments + 8 * (_bases.length + given.length),
          ),
        ));
        given.add(v);
      }
    }

    final trip = <(ValueId, WordOp)>[];
    for (final (id, op) in _trip) {
      switch (op) {
        case RetainReference():
          break;
        // Only an address moves on with the counter.
        case AddI64(:final left, :final right) when right == _counter:
          trip.add((id, AddI64(bases[left]!, right)));
        default:
          for (final input in op.inputs) {
            need(input);
          }
          trip.add((id, op));
      }
    }
    final none = _add(out, ConstI64(0));
    final firsts = [for (final part in _parts) part.first];
    for (final input in firsts) {
      need(input);
    }
    final size = _add(out, ConstI64(16 * _vectors));
    ValueId bound(int at) =>
        _add(out, MulI64(_add(out, LoadWord(range, .word, at)), size));
    final first = bound(rangeRecord.first), past = bound(rangeRecord.past);
    final ends = <(ValueId, WordOp)>[];
    final sum = _loop.sums.singleOrNull;
    final result = sum == null
        ? _add(ends, ConstI64(0))
        : _total(sum, none, ends);
    const start = BlockId(0), trips = BlockId(1), end = BlockId(2);
    final body = LirFunction(
      division._next,
      withoutUnused([
        BasicBlock(start, [range], out, Jump(Edge(trips, [first, ...firsts]))),
        _round(trips, trip, past, Edge(end)),
        BasicBlock(end, const [], ends, Return(result)),
      ], _names._value),
    );
    return (body, given);
  }
}
