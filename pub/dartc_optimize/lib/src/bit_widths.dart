part of '../dartc_optimize.dart';

/// How many of the lower bits of each value can be ones.
final class _Widths(
  final MirFunction _body,
  final MirFunction? Function(Declaration) _bodyOf, [
  final int _depth = 0,
]) {
  /// The parameters that every edge gives less than 2^32.
  late final Set<ValueId> _short = _findShort();

  Set<ValueId> _findShort() {
    final arguments = _body.arguments;
    final short = {...arguments.keys};
    if (short.length > 64) return const {};
    bool isWide(ValueId p) => arguments[p]!.any((v) => _of(v, short) > 32);
    for (var known = -1; known != short.length;) {
      known = short.length;
      short.removeAll(short.where(isWide).toList());
      _known.clear();
    }
    return short;
  }

  final _known = <ValueId, int>{};

  int of(ValueId v) => _of(v, _short);

  /// How many values are being looked at, each for the one before it.
  var _under = 0;

  int _of(ValueId v, Set<ValueId> short) {
    if (_known[v] case final bits?) return bits;
    if (_under == 64) return 64;
    _under++;
    final bits = min(64, _find(v, short));
    _under--;
    return _known[v] = bits;
  }

  int _find(ValueId v, Set<ValueId> short) {
    final op = _body.operations[v];
    int? count(ValueId v) => switch (_body.operations[v]) {
      IntLiteral(:final value) when value >= 0 && value < 64 => value,
      _ => null,
    };
    return switch (op) {
      null => short.contains(v) ? 32 : 64,
      IntLiteral(:final value) => value < 0 ? 64 : value.bitLength,
      ReadSpan(:final bytes, signed: false) ||
      SwapBytes(:final bytes) => 8 * bytes,
      IntRotateRight32() => 32,
      IntAnd(:final left, :final right) => min(
        _of(left, short),
        _of(right, short),
      ),
      IntOr(:final left, :final right) || IntXor(:final left, :final right) =>
        max(_of(left, short), _of(right, short)),
      IntShiftLeft(:final left, :final right) => switch (count(right)) {
        final n? => _of(left, short) + n,
        null => 64,
      },
      IntShiftRight(:final left, :final right, :final signed) => switch ((
        _of(left, short),
        count(right),
      )) {
        (64, _) when signed => 64,
        (final width, final n?) => max(0, width - n),
        (final width, null) => width,
      },
      StaticCall(:final target) => _ofCall(target),
      _ => 64,
    };
  }

  int _ofCall(Declaration target) {
    final body = _depth < 2 ? _bodyOf(target) : null;
    if (body == null) return 64;
    final widths = _Widths(body, _bodyOf, _depth + 1);
    return [
      for (final block in body.blocks)
        if (block.end case Return(:final value, rest: [])) widths.of(value),
    ].fold(0, max);
  }
}
