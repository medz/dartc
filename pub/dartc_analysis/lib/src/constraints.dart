import 'algebra.dart';
import 'closures.dart';
import 'defaults.dart';
import 'ids.dart';
import 'rewriting.dart';
import 'subtypes.dart';
import 'types.dart';

/// Looks for the type arguments of one call. Each match of two types says
/// between which types they have to be.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/inference.md#L644-L996)
final class Constraints(
  final Algebra _algebra,

  /// The first of the type parameters to be solved, and how many they are.
  final VariableId _first,
  final int _count, {

  /// Whether the bound of one type parameter tells something of another one.
  final bool _learnsFromBounds = true,
}) {
  Types get _types => _algebra.types;
  Subtypes get _subtypes => _algebra.subtypes;
  Closures get _closures => _algebra.closures;

  /// The type parameters by their index, and what they are above and below.
  final _log = <_Constraint>[];

  /// The index of [type] if it is one of the type parameters, or -1.
  int _indexOf(TypeId type) {
    if (_types.kind(type) != .variable) return -1;
    final index = _types.variableOf(type).index - _first.index;
    return index < _count ? index : -1;
  }

  /// How long [_log] was before the bound of a type parameter was added for its
  /// own solution alone.
  int? _logged;

  /// Whether [a] can be a subtype of [b]. If it can not, nothing is learned.
  bool match(TypeId a, TypeId b) {
    if (a == TypeId.unknown || b == TypeId.unknown) return true;
    final indexA = _indexOf(a), indexB = _indexOf(b);
    if (indexA >= 0) {
      if (indexA != indexB) {
        _log.add(_Constraint(indexA, upper: b));
      }
      return true;
    }
    if (indexB >= 0) {
      _log.add(_Constraint(indexB, lower: a));
      return true;
    }
    if (a == b) return true;
    if (!_types.isOpen(a) && !_types.isOpen(b)) {
      if (_types.isKnown(a) && _types.isKnown(b)) {
        return _subtypes.isSubtype(a, b);
      }
    }
    return _try(() => _match(a, b, _types.kind(a), _types.kind(b)));
  }

  bool _try(bool Function() attempt) {
    final length = _log.length;
    if (attempt()) return true;
    _log.length = length;
    return false;
  }

  /// Whether [a] matches [b] and something is learned by that.
  bool _teaches(TypeId a, TypeId b) {
    final length = _log.length;
    return match(a, b) && _log.length > length;
  }

  bool _match(TypeId a, TypeId b, TypeKind kindA, TypeKind kindB) {
    if (kindB == .futureOr) {
      final part = _types.partOf(b);
      if (kindA == .futureOr && match(_types.partOf(a), part)) return true;
      final future = _futureOf(part);
      if (_teaches(a, future) || match(a, part) || match(a, future)) {
        return true;
      }
    }
    if (kindB == .nullable) {
      final part = _types.partOf(b);
      if (kindA == .nullable && match(_types.partOf(a), part)) return true;
      if (kindA == .dynamicType || kindA == .voidType) {
        if (match(_types.interface(_algebra.classes.object), part)) return true;
      }
      if (_teaches(a, part) || match(a, TypeId.nullType) || match(a, part)) {
        return true;
      }
    }
    if (kindA == .futureOr) {
      final part = _types.partOf(a);
      return match(_futureOf(part), b) && match(part, b);
    }
    if (kindA == .nullable) {
      return match(_types.partOf(a), b) && match(TypeId.nullType, b);
    }
    if (_subtypes.isTop(b) || kindA == .never) return true;
    if (_subtypes.isObjectType(b)) return _subtypes.isObject(a);
    if (kindA == .nullType) return kindB == .nullType;
    if (kindA == .promoted) return match(_types.promotionOf(a), b);
    if (kindA == .variable) {
      return match(_types.boundOf(_types.variableOf(a)), b);
    }
    if (kindB == .interface) return _matchInterface(a, b, kindA);
    if (kindA != kindB) return false;
    if (kindA == .record) return _matchRecords(a, b);
    return kindA == .function && _matchFunctions(a, b);
  }

  TypeId _futureOf(TypeId type) =>
      _types.interface(_algebra.classes.future, [type]);

  bool _matchInterface(TypeId a, TypeId b, TypeKind kindA) {
    final type = _types.classOf(b), classes = _algebra.classes;
    if (kindA == .function) return type == classes.function;
    if (kindA == .record) return type == classes.record;
    if (kindA != .interface) return false;
    final own = classes.supertypeOf(a, type);
    if (own == TypeId.none) return false;
    for (var i = 0; i < _types.count(b); i++) {
      if (!match(_types.typeAt(own, i), _types.typeAt(b, i))) return false;
    }
    return true;
  }

  bool _matchRecords(TypeId a, TypeId b) {
    final positional = _types.positionalFields(a);
    final named = _types.namedFields(a);
    if (positional != _types.positionalFields(b) ||
        named != _types.namedFields(b)) {
      return false;
    }
    for (var i = 0; i < positional; i++) {
      if (!match(_types.typeAt(a, i), _types.typeAt(b, i))) return false;
    }
    for (var i = 0; i < named; i++) {
      final own = _types.namedField(a, i), other = _types.namedField(b, i);
      if (own.name != other.name || !match(own.type, other.type)) return false;
    }
    return true;
  }

  bool _matchFunctions(TypeId a, TypeId b) {
    final own = _types.shapeOf(a), other = _types.shapeOf(b);
    final count = own.variableCount;
    if (count != other.variableCount) return false;
    if (count == 0) return _matchPlain(own, other);
    for (var i = 0; i < count; i++) {
      final boundA = own.bound(i), boundB = other.bound(i);
      if (!match(boundA, boundB) || !match(boundB, boundA)) return false;
    }
    final (first, variables) = _types.openFunction(_types.isKnown(a) ? b : a);
    final length = _log.length;
    final fits = _matchPlain(
      _types.shapeOf(_types.instantiate(a, variables)),
      _types.shapeOf(_types.instantiate(b, variables)),
    );
    if (!fits) return false;
    // The type parameters of the functions mean nothing outside of them.
    for (var i = length; i < _log.length; i++) {
      final _Constraint(:index, :lower, :upper) = _log[i];
      _log[i] = _Constraint(
        index,
        lower: _closures.greatestWithout(lower, first, count),
        upper: _closures.leastWithout(upper, first, count),
      );
    }
    return true;
  }

  bool _matchPlain(FunctionShape a, FunctionShape b) {
    if (a.required > b.required || b.positionalCount > a.positionalCount) {
      return false;
    }
    if (!match(a.result, b.result)) return false;
    for (var i = 0; i < b.positionalCount; i++) {
      if (!match(b.positional(i), a.positional(i))) return false;
    }
    for (var i = 0; i < b.namedCount; i++) {
      final other = b.named(i), index = a.indexOf(other.name);
      if (index < 0 || !match(other.type, a.named(index).type)) return false;
    }
    for (var i = 0; i < a.namedCount; i++) {
      final own = a.named(i);
      if (!own.isRequired) continue;
      final index = b.indexOf(own.name);
      if (index < 0 || !b.named(index).isRequired) return false;
    }
    return true;
  }

  // Solutions.

  ({TypeId lower, TypeId upper}) _merged(int index) {
    var lower = TypeId.unknown, upper = TypeId.unknown;
    for (final constraint in _log) {
      if (constraint.index != index) continue;
      lower = _algebra.bounds.up(lower, constraint.lower);
      upper = _algebra.bounds.down(upper, constraint.upper);
    }
    return (lower: lower, upper: upper);
  }

  /// Schemas for the type parameters by what was learned until now. What is
  /// already known in [partial] stays.
  List<TypeId> solveInPart(List<TypeId> partial) =>
      _demoted(_solve(partial, isGrounded: false));

  /// Types for the type parameters. One that nothing is known about has its
  /// bound, or `dynamic` without one. [isBounded] tells if one is written, for
  /// those with the bound `Object?`.
  List<TypeId> solve(
    List<TypeId> partial, {
    bool Function(int index)? isBounded,
  }) {
    final types = _solve(partial, isGrounded: true);
    if (!types.contains(TypeId.unknown)) return _demoted(types);
    final values = defaultArguments(_types, _first, [
      for (var i = 0; i < _count; i++)
        types[i] != TypeId.unknown
            ? types[i]
            : _hasBound(i) || (isBounded?.call(i) ?? false)
            ? _boundOf(i)
            : TypeId.dynamicType,
    ], List.filled(_count, .covariant));
    return _demoted(values);
  }

  TypeId _boundOf(int index) =>
      _types.boundOf(VariableId(_first.index + index));

  bool _hasBound(int index) => !_subtypes.isTop(_boundOf(index));

  List<TypeId> _solve(List<TypeId> partial, {required bool isGrounded}) {
    final solution = [...partial];
    for (var i = 0; i < _count; i++) {
      if (_types.isKnown(solution[i])) continue;
      final own = _solution(_merged(i));
      if (_hasBound(i) && (isGrounded || _types.isKnown(own))) {
        if (_boundInstead(i, solution) case final bound?) {
          solution[i] = bound;
          continue;
        }
      }
      final merged = _merged(i);
      solution[i] = isGrounded ? _groundedSolution(merged) : _solution(merged);
      if (_logged case final length?) {
        _log.length = length;
        _logged = null;
      }
    }
    return solution;
  }

  /// Learns from the bound of the type parameter at [index]. What it says of
  /// the others stays: `A<X extends Iterable<Y>, Y>(X x)` has its `Y` from it.
  /// Returns the bound if it has to stand for a type that all others are below,
  /// such as `dynamic`.
  TypeId? _boundInstead(int index, List<TypeId> solution) {
    final (:lower, :upper) = _merged(index);
    if (lower != TypeId.unknown) {
      final length = _log.length, fits = match(lower, _boundOf(index));
      if (!_learnsFromBounds) _log.length = length;
      if (fits) return null;
    } else if (upper == TypeId.unknown) {
      // The bound alone says nothing that the defaults do not.
      return null;
    }
    final bound = _boundIn(solution, index);
    if (lower == TypeId.unknown) {
      _logged = _log.length;
      _log.add(_Constraint(index, upper: bound));
      return null;
    }
    final isAbove = _types.isKnown(lower) && _subtypes.isTop(lower);
    return isAbove && _types.isKnown(bound) ? bound : null;
  }

  TypeId _solution(({TypeId lower, TypeId upper}) merged) {
    final (:lower, :upper) = merged;
    if (lower != TypeId.unknown && _types.isKnown(lower)) return lower;
    if (_types.isKnown(upper)) return upper;
    return lower != TypeId.unknown ? lower : upper;
  }

  /// The [solution] with other types for those of promoted type parameters,
  /// which are not type arguments: the type parameter itself, or what that is
  /// known to be where only this fits. One can be the bound of another.
  List<TypeId> _demoted(List<TypeId> solution) {
    final promoted = [
      for (final (i, type) in solution.indexed)
        if (_types.kind(type) == .promoted) (i, type),
    ];
    if (promoted.isEmpty) return solution;
    final types = [...solution];
    for (final (i, type) in promoted) {
      types[i] = _types.variable(_types.variableOf(type));
    }
    for (var isDone = false; !isDone;) {
      isDone = true;
      for (final (i, type) in promoted) {
        final known = _types.promotionOf(type);
        if (types[i] == known || _fits(i, types)) continue;
        types[i] = known;
        isDone = false;
      }
    }
    return types;
  }

  TypeId _boundIn(List<TypeId> solution, int index) =>
      _types.substitute(_boundOf(index), _first, solution);

  /// Whether the type at [index] in [solution] is one that is allowed there. A
  /// type parameter that nothing is known of yet can be as far as its bound.
  bool _fits(int index, List<TypeId> solution) {
    final bound = _boundIn([
      for (final (i, type) in solution.indexed)
        type == TypeId.unknown ? _boundOf(i) : type,
    ], index);
    return [bound, _merged(index).upper].every(
      (above) =>
          !_types.isKnown(above) || _subtypes.isSubtype(solution[index], above),
    );
  }

  TypeId _groundedSolution(({TypeId lower, TypeId upper}) merged) {
    final type = _solution(merged);
    if (type == TypeId.unknown || _types.isKnown(type)) return type;
    return type == merged.lower
        ? _closures.least(type)
        : _closures.greatest(type);
  }
}

/// What the type parameter [index] is above and below.
final class const _Constraint(
  final int index, {
  final TypeId lower = TypeId.unknown,
  final TypeId upper = TypeId.unknown,
});
