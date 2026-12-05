import 'block.dart';
import 'instruction.dart';
import 'low_bits.dart';
import 'value.dart';

const _maxInt = 0x7fffffffffffffff;

/// Integer facts for one function. Nonnegative upper bounds are found in one
/// pass over its blocks in reverse postorder.
///
/// A block parameter is known only where every edge to it comes from a block
/// already passed, so a loop leaves what it carries unknown.
final class IntegerFacts() {
  /// The low bits needed to simplify division by two.
  late final lowBits = LowBits();

  final _largest = <LirValue, int>{};

  /// The largest value of [value] if it is never negative, or null.
  int? operator [](LirValue value) => switch (value) {
    ConstInt(:final value) => value >= 0 ? value : null,
    _ => _largest[value],
  };

  /// Notes the parameters of [block], which [edges] go to.
  void enter(LirBlock block, Iterable<LirEdge> edges) {
    final parameters = block.parameters;
    // The parameters of the entry are the arguments.
    if (edges.isEmpty) return;
    final largest = List<int?>.filled(parameters.length, 0);
    for (final edge in edges) {
      if (edge.arguments.length != parameters.length) return;
      for (var i = 0; i < parameters.length; i++) {
        final value = largest[i], argument = this[edge.arguments[i]];
        largest[i] = value == null || argument == null
            ? null
            : value > argument
            ? value
            : argument;
      }
    }
    for (var i = 0; i < parameters.length; i++) {
      if (largest[i] case final value?) _largest[parameters[i]] = value;
    }
  }

  /// Notes [instruction], whose inputs are noted already.
  void note(LirInstruction instruction) {
    if (_of(instruction) case final largest?) _largest[instruction] = largest;
  }

  int? _of(LirInstruction instruction) {
    switch (instruction) {
      case Load(:final width):
        return switch (width) {
          .u8 => 0xff,
          .u16 => 0xffff,
          .u32 => 0xffffffff,
          _ => null,
        };
      case IntBinary(:final op, :final left, :final right):
        return _binary(op, this[left], this[right], right);
      default:
        return null;
    }
  }

  int? _binary(IntOp op, int? a, int? b, LirValue right) {
    switch (op) {
      case .and:
        return a == null || b != null && b < a ? b : a;
      case .shr when right is ConstInt && right.value > 0:
        return (a ?? -1) >>> right.value;
      case .shr || .sar:
        return a;
      case .div:
        return b == null ? null : a;
      default:
        if (a == null || b == null) return null;
    }
    return switch (op) {
      .or || .xor => (1 << (a > b ? a : b).bitLength) - 1,
      .add when a <= _maxInt - b => a + b,
      .mul when b == 0 || a <= _maxInt ~/ b => a * b,
      .shl when b < 63 && a <= _maxInt >> b => a << b,
      .rem => a < b ? a : b - 1,
      _ => null,
    };
  }

  /// Whether [relation] holds of [value] and [constant], if their ranges tell.
  bool? decides(Relation relation, LirValue value, int constant) {
    final largest = this[value];
    if (largest == null) return null;
    // Of values that are not negative, unsigned orderings are the same.
    if (relation.isUnsigned && constant < 0) return null;
    return switch (relation) {
      .lt || .ult when largest < constant => true,
      .lt || .ult when constant <= 0 => false,
      .le || .ule when largest <= constant => true,
      .le || .ule when constant < 0 => false,
      .gt || .ugt when constant < 0 => true,
      .gt || .ugt when largest <= constant => false,
      .ge || .uge when constant <= 0 => true,
      .ge || .uge when largest < constant => false,
      .eq when constant < 0 || largest < constant => false,
      .ne when constant < 0 || largest < constant => true,
      _ => null,
    };
  }
}
