import 'dart:typed_data';

import 'package:dartc_compiler/hir.dart';

/// The 64 bits of [value].
int bitsOf(double value) => (ByteData(8)..setFloat64(0, value)).getInt64(0);

typedef EmitInstruction = HirValue Function(HirInstruction);

/// Reuse existing operands directly. Only new instructions go through [emit].
/// Returning [instruction] leaves placement to the caller.
HirValue reduce(
  HirInstruction instruction,
  EmitInstruction emit,
) => switch (instruction) {
  HirIntBinary() => _integer(instruction, emit),
  HirFloatBinary() => _float(instruction, emit),
  HirBoolBinary() => _boolean(instruction, emit),
  HirUnary() => _unary(instruction, emit),
  HirCompare() => _compare(instruction, emit),
  // Where a test before shows that it cannot be, boxes of others are unboxed.
  HirUnbox(:final field, object: HirBox(:final target, :final value))
      when target.fields.single == field =>
    value,
  // What is known of the box stays known of the object.
  HirBox(:final target, value: HirUnbox(:final field, :final object))
      when target.fields.single == field =>
    emit(HirRefine(object, {target})),
  HirMachine(op: .isSame, arguments: [final left, final right]) => emit(
    HirCompare(.equal, left, right),
  ),
  HirLoad(:final field, object: HirStatic(:final object))
      when object.fields[field] != null =>
    emit(_constant(object.fields[field]!)),
  HirUnbox(:final field, object: HirStatic(:final object))
      when object.fields.containsKey(field) =>
    emit(_constant(object.fields[field]!)),
  // Where a test before shows that it cannot be, others are taken for arrays.
  HirLength(array: HirStatic(object: HirConstObject(:final elements?))) => emit(
    HirConst(elements.length),
  ),
  HirLength(array: HirNewArray(:final length)) => length,
  _ => instruction,
};

HirInstruction _constant(Object value) => switch (value) {
  HirConstObject() => HirStatic(value),
  _ => HirConst(value),
};

bool _isConstant(HirValue value, Object constant) =>
    value is HirConst && value.value == constant;

HirValue _integer(HirIntBinary binary, EmitInstruction emit) {
  final HirIntBinary(:operator, :left, :right) = binary;
  if (left is HirConst && right is HirConst) {
    final result = _foldIntegers(
      operator,
      left.value as int,
      right.value as int,
    );
    return result == null ? binary : emit(HirConst(result));
  }
  final isSame = identical(left, right);
  return switch (operator) {
    .add || .or || .xor when _isConstant(left, 0) => right,
    .add ||
    .subtract ||
    .or ||
    .xor ||
    .shiftLeft ||
    .shiftRight ||
    .shiftRightUnsigned when _isConstant(right, 0) => left,
    .multiply when _isConstant(left, 1) => right,
    .multiply || .divide when _isConstant(right, 1) => left,
    .and when _isConstant(left, -1) => right,
    .and when _isConstant(right, -1) => left,
    .and || .or when isSame => left,
    .subtract || .xor when isSame => emit(HirConst(0)),
    .multiply || .and when _isConstant(left, 0) => left,
    .multiply || .and when _isConstant(right, 0) => right,
    _ => binary,
  };
}

int? _foldIntegers(HirIntOperator operator, int left, int right) =>
    switch (operator) {
      .add => left + right,
      .subtract => left - right,
      .multiply => left * right,
      .divide => right == 0 ? null : left ~/ right,
      .modulo => right == 0 ? null : left % right,
      .and => left & right,
      .or => left | right,
      .xor => left ^ right,
      .shiftLeft => right < 0 ? null : left << right,
      .shiftRight => right < 0 ? null : left >> right,
      .shiftRightUnsigned => right < 0 ? null : left >>> right,
    };

HirValue _float(HirFloatBinary binary, EmitInstruction emit) {
  final HirFloatBinary(:operator, :left, :right) = binary;
  if (left is! HirConst || right is! HirConst) return binary;
  final a = left.value as double, b = right.value as double;
  return emit(
    HirConst(switch (operator) {
      .add => a + b,
      .subtract => a - b,
      .multiply => a * b,
      .divide => a / b,
      .modulo => a % b,
    }),
  );
}

HirValue _boolean(HirBoolBinary binary, EmitInstruction emit) {
  final HirBoolBinary(:operator, :left, :right) = binary;
  for (final (constant, other) in [(left, right), (right, left)]) {
    if (constant is! HirConst) continue;
    final isTrue = constant.value as bool;
    return switch (operator) {
      .and => isTrue ? other : constant,
      .or => isTrue ? constant : other,
      .xor => isTrue ? emit(HirUnary(.not, other)) : other,
    };
  }
  if (!identical(left, right)) return binary;
  return operator == .xor ? emit(HirConst(false)) : left;
}

HirValue _unary(HirUnary unary, EmitInstruction emit) {
  final HirUnary(:operator, :operand) = unary;
  if (operand is HirUnary && operand.operator == operator) {
    if (operator == .not || operator == .negateInt || operator == .complement) {
      return operand.operand;
    }
  }
  if (operator == .not && operand is HirCompare) {
    final HirCompare(:relation, :left, :right) = operand;
    // Comparisons of doubles may all be false.
    if (relation.isEquality || left.type == .integer) {
      return emit(HirCompare(_opposite(relation), left, right));
    }
  }
  if (operand is! HirConst) return unary;
  final value = operand.value;
  return switch (operator) {
    .negateInt => emit(HirConst(-(value as int))),
    .complement => emit(HirConst(~(value as int))),
    .negateFloat => emit(HirConst(-(value as double))),
    .not => emit(HirConst(!(value as bool))),
    .intToFloat => emit(HirConst((value as int).toDouble())),
    _ => unary,
  };
}

HirRelation _opposite(HirRelation relation) => switch (relation) {
  .equal => .notEqual,
  .notEqual => .equal,
  .less => .greaterOrEqual,
  .lessOrEqual => .greater,
  .greater => .lessOrEqual,
  .greaterOrEqual => .less,
};

/// The comparisons whose answers follow from [compare] giving [holds], with
/// those answers.
Iterable<(HirCompare, bool)> impliedBy(
  HirCompare compare, {
  required bool holds,
}) sync* {
  final HirCompare(:relation, :left, :right) = compare;
  final HirRelation swapped = switch (relation) {
    .less => .greater,
    .lessOrEqual => .greaterOrEqual,
    .greater => .less,
    .greaterOrEqual => .lessOrEqual,
    _ => relation,
  };
  yield (HirCompare(swapped, right, left), holds);
  // Comparisons of doubles may all be false.
  if (relation.isEquality || left.type == .integer) {
    yield (HirCompare(_opposite(relation), left, right), !holds);
    yield (HirCompare(_opposite(swapped), right, left), !holds);
  }
}

HirValue _compare(HirCompare compare, EmitInstruction emit) {
  final HirCompare(:relation, :left, :right) = compare;
  if (left is HirConst && right is HirConst) {
    return emit(HirConst(_holds(relation, left.value, right.value)));
  }
  if (left.type == .reference) return _identity(compare, emit);
  if (left.type == .boolean) {
    for (final (constant, other) in [(left, right), (right, left)]) {
      if (constant is! HirConst) continue;
      return constant.value == (relation == .equal)
          ? other
          : emit(HirUnary(.not, other));
    }
  }
  // NaN is not equal to itself.
  if (identical(left, right) && left.type != .float) {
    return emit(
      HirConst(
        relation == .equal ||
            relation == .lessOrEqual ||
            relation == .greaterOrEqual,
      ),
    );
  }
  return compare;
}

bool _holds(HirRelation relation, Object a, Object b) {
  if (relation.isEquality) return (a == b) == (relation == .equal);
  a as num;
  b as num;
  return switch (relation) {
    .less => a < b,
    .lessOrEqual => a <= b,
    .greater => a > b,
    _ => a >= b,
  };
}

/// Whether [value] is certainly an object, and not null.
bool isObject(HirValue value) =>
    value is HirNew ||
    value is HirNewArray ||
    value is HirBox ||
    value is HirRefine ||
    value is HirStatic;

/// [value] without what [HirRefine] says of it.
HirValue unrefined(HirValue value) =>
    value is HirRefine ? unrefined(value.value) : value;

HirValue _identity(HirCompare compare, EmitInstruction emit) {
  final HirCompare(:relation, :left, :right) = compare;
  final bool isSame;
  if (identical(unrefined(left), unrefined(right)) ||
      left is HirNull && right is HirNull) {
    isSame = true;
  } else if (left is HirNull && isObject(right) ||
      right is HirNull && isObject(left)) {
    isSame = false;
  } else {
    return compare;
  }
  return emit(HirConst(isSame == (relation == .equal)));
}
