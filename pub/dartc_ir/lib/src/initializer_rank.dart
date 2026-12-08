part of '../initialization.dart';

// A word is (slope * x + offset) modulo 2^64. Other slopes become unknown.
typedef _Term = (int, int);
const _x = (1, 0);
final _min = -(BigInt.one << 63), _max = -_min - BigInt.one;

/// Strong induction over a signed word. Every recursive entry must preserve
/// the other known inputs and move strictly toward the same end of the word.
bool _ranked(
  _Graph graph,
  Declaration root,
  List<int?> input,
  int argc,
  int rank,
  bool rises,
) {
  final start = BigInt.from(input[rank]!);
  final end = rises ? _max : start;
  var low = rises ? start : _min;
  final entry = <_Term?>[
    for (final (i, n) in input.indexed)
      i == rank
          ? _x
          : n == null
          ? null
          : (0, n),
  ];
  try {
    while (low <= end) {
      final run = _Induction(graph, root, entry, rank, rises, low, end);
      run.call(root, entry.sublist(0, argc), entry.sublist(argc));
      // This path covers the whole interval through high, including its end.
      low = run.high + BigInt.one;
    }
    return true;
  } on _Unproven {
    return false;
  }
}

/// Follows the path taken at low. Comparisons shorten its interval only where
/// signed order or the wrapping of an operand changes. No recursive unfolding.
final class _Induction(
  super.graph,
  final Declaration root,
  final List<_Term?> entry,
  final int rank,
  final bool rises,
  final BigInt low,
  var BigInt high,
) extends _Evaluation<_Term> {
  final _inside = <Declaration>{};

  @override
  _Term literal(int value) => (0, value);
  @override
  bool? truth(_Term? value) => switch (value) {
    (0, final n) => n != 0,
    _ => null,
  };

  @override
  _Term? binary(MirOp op, _Term left, _Term right) {
    if (op is IntLess) return literal(_less(left, right) ? 1 : 0);
    final add = op is IntAdd;
    final slope = add ? left.$1 + right.$1 : left.$1 - right.$1;
    return slope.abs() > 1
        ? null
        : (slope, add ? left.$2 + right.$2 : left.$2 - right.$2);
  }

  @override
  _Term? evaluate(Declaration id, List<_Term?> args, List<_Term?> words) {
    if (!_inside.add(id)) {
      if (id != root) throw const _Unproven();
      final next = [...args, ...words];
      for (final (i, initial) in entry.indexed) {
        if (i != rank && initial != null && next[i] != initial) {
          throw const _Unproven();
        }
      }
      final n = next[rank];
      if (n == null || !(rises ? _less(_x, n) : _less(n, _x))) {
        throw const _Unproven();
      }
      graph.forget(words);
      return null;
    }
    try {
      return path(id, args, words);
    } finally {
      _inside.remove(id);
    }
  }

  void _through(BigInt distance) {
    final last = low + distance;
    if (last < high) high = last;
  }

  BigInt _signed(_Term term) {
    final (slope, offset) = term;
    final value = (BigInt.from(slope) * low + BigInt.from(offset)).toSigned(64);
    if (slope > 0) _through(_max - value);
    if (slope < 0) _through(value - _min);
    return value;
  }

  bool _less(_Term left, _Term right) {
    final diff = _signed(left) - _signed(right), step = left.$1 - right.$1;
    if (diff.isNegative && step > 0) {
      _through((-diff - BigInt.one) ~/ BigInt.from(step));
    }
    if (!diff.isNegative && step < 0) _through(diff ~/ BigInt.from(-step));
    return diff.isNegative;
  }
}
