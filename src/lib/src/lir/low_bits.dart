import 'package:dartc_compiler/graph.dart';

import 'instruction.dart';
import 'value.dart';

/// Bit zero of an SSA value, optionally flipped. A null source stands for zero.
typedef _Bit = (LirValue? source, bool flipped);

/// Computes low bits only for operands of truncating division by two.
final class LowBits() {
  final _bits = <IntBinary, _Bit>{};

  bool isEven(IntBinary value) {
    final known = _bits[value];
    if (known != null) return known == (null, false);
    for (final node in reversePostorder<LirValue>(value, _inputs).reversed) {
      if (node is IntBinary && !_bits.containsKey(node)) {
        _bits[node] = _binary(node);
      }
    }
    return _bit(value) == (null, false);
  }

  Iterable<LirValue> _inputs(LirValue value) {
    if (value is! IntBinary || _bits.containsKey(value)) return const [];
    return switch (value) {
      IntBinary(op: .add || .sub || .xor || .mul || .and || .or) =>
        value.inputs,
      IntBinary(op: .shl, right: ConstInt(value: 0)) => [value.left],
      _ => const [],
    };
  }

  _Bit _bit(LirValue value) => switch (value) {
    ConstInt(:final value) => (null, value.isOdd),
    IntBinary() => _bits[value] ?? (value, false),
    _ => (value, false),
  };

  _Bit _binary(IntBinary value) {
    if (value case IntBinary(op: .shl, right: ConstInt(value: final amount))) {
      if (amount == 0) return _bit(value.left);
      if (amount > 0 && amount < 64) return (null, false);
    }
    final a = _bit(value.left), b = _bit(value.right);
    switch (value.op) {
      case .add || .sub || .xor:
        final flipped = a.$2 != b.$2;
        if (a.$1 == b.$1) return (null, flipped);
        if (a.$1 == null) return (b.$1, flipped);
        if (b.$1 == null) return (a.$1, flipped);
      case .mul || .and || .or:
        // Multiplication and AND both take the AND of the low bits.
        final absorbing = value.op == .or;
        if (a.$1 == null) return a.$2 == absorbing ? a : b;
        if (b.$1 == null) return b.$2 == absorbing ? b : a;
        if (a.$1 == b.$1) return a.$2 == b.$2 ? a : (null, absorbing);
      default:
        break;
    }
    return (value, false);
  }
}
