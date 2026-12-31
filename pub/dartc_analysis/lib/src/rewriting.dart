import 'package:dartc_syntax/dartc_syntax.dart';

import 'ids.dart';
import 'types.dart';

/// Makes types out of others by putting something in the place of their type
/// parameters.
extension Rewriting on Types {
  /// [type] with the [arguments] in the place of the type parameters from
  /// [first] on.
  TypeId substitute(TypeId type, VariableId first, List<TypeId> arguments) {
    if (arguments.isEmpty || !isOpen(type)) return type;
    return _Substitution(this, first.index, arguments).of(type, 0);
  }

  /// [type] as a part of a function type whose type parameters are the [count]
  /// ones from [first] on.
  TypeId close(TypeId type, VariableId first, int count) =>
      count == 0 || !isOpen(type)
      ? type
      : _Closing(this, first.index, count).of(type, 0);

  /// The type of a function whose type parameters are the [count] ones from
  /// [first] on, and which is of [type] inside.
  TypeId generalize(TypeId type, VariableId first, int count) {
    if (count == 0) return type;
    TypeId inside(TypeId part) => close(part, first, count);
    return _copy(
      shapeOf(type),
      inside,
      bounds: [
        for (var i = 0; i < count; i++)
          inside(writtenBoundOf(VariableId(first.index + i))),
      ],
    );
  }

  /// [type], a part of a function type with type parameters, with the
  /// [arguments] in their place.
  TypeId open(TypeId type, List<TypeId> arguments) =>
      looseness(type) == 0 ? type : _Opening(this, arguments).of(type, 0);

  /// [type] inside of [by] more function types with type parameters.
  TypeId deepen(TypeId type, int by) =>
      by == 0 || looseness(type) == 0 ? type : _Deepening(this, by).of(type, 0);

  /// The type of the function [type] once it has these type [arguments].
  TypeId instantiate(TypeId type, List<TypeId> arguments) {
    final shape = shapeOf(type), opening = _Opening(this, arguments);
    return _copy(shape, (part) => opening.of(part, 0), bounds: const []);
  }

  /// Type parameters in the place of those that the function [type] has, to
  /// look at what is inside of it.
  (VariableId first, List<TypeId> all) openFunction(TypeId type) {
    final shape = shapeOf(type), count = shape.variableCount;
    final first = addVariables(List.filled(count, NameId.none));
    final all = [
      for (var i = 0; i < count; i++) variable(VariableId(first.index + i)),
    ];
    for (var i = 0; i < count; i++) {
      setBound(VariableId(first.index + i), open(shape.bound(i), all));
    }
    return (first, all);
  }

  /// New type parameters with the bounds of the [count] ones from [first] on.
  (VariableId first, List<TypeId> all) renew(VariableId first, int count) {
    final own = addVariables([
      for (var i = 0; i < count; i++) nameOf(VariableId(first.index + i)),
    ]);
    final all = [
      for (var i = 0; i < count; i++) variable(VariableId(own.index + i)),
    ];
    for (var i = 0; i < count; i++) {
      final bound = writtenBoundOf(VariableId(first.index + i));
      setBound(VariableId(own.index + i), substitute(bound, first, all));
    }
    return (own, all);
  }

  /// Calls [see] with each type parameter of a declaration that is in [type].
  void eachVariable(TypeId type, void Function(VariableId variable) see) {
    if (!isOpen(type)) return;
    if (kind(type) == .variable) return see(variableOf(type));
    if (kind(type) == .promoted) see(variableOf(type));
    mapParts(type, (part) {
      eachVariable(part, see);
      return part;
    });
  }

  /// The type of a function like [shape] that returns [result].
  TypeId withResult(FunctionShape shape, TypeId result) => function(
    result,
    positional: [
      for (var i = 0; i < shape.positionalCount; i++) shape.positional(i),
    ],
    required: shape.required,
    named: [for (var i = 0; i < shape.namedCount; i++) shape.named(i)],
  );

  /// The type of a function like [shape] whose type parameters have these
  /// [bounds].
  TypeId withBounds(FunctionShape shape, List<TypeId> bounds) =>
      _copy(shape, (part) => part, bounds: bounds);

  TypeId _copy(
    FunctionShape shape,
    TypeId Function(TypeId) map, {
    TypeId Function(TypeId)? mapParameter,
    TypeId Function(TypeId)? mapBound,
    List<TypeId>? bounds,
  }) => function(
    map(shape.result),
    bounds:
        bounds ??
        [
          for (var i = 0; i < shape.variableCount; i++)
            (mapBound ?? map)(shape.bound(i)),
        ],
    positional: [
      for (var i = 0; i < shape.positionalCount; i++)
        (mapParameter ?? map)(shape.positional(i)),
    ],
    required: shape.required,
    named: [
      for (var i = 0; i < shape.namedCount; i++)
        shape.named(i).withType((mapParameter ?? map)(shape.named(i).type)),
    ],
  );

  TypeId _mapAlias(
    TypeId type,
    TypeId Function(TypeId) map,
    TypeId Function(TypeId) mapParameter,
    TypeId Function(TypeId) mapBound,
  ) {
    final arguments = aliasArguments(type), variances = aliasVariances(type);
    for (var i = 0; i < arguments.length; i++) {
      final variance = variances[i];
      final mapOwn = variance == .contravariant
          ? mapParameter
          : variance == .invariant
          ? mapBound
          : map;
      arguments[i] = mapOwn(arguments[i]);
    }
    return alias(aliasOf(type), arguments, variances);
  }

  /// [type] with [map] applied to each of its parts, but [mapParameter] to the
  /// parameters of a function and [mapBound] to the bounds of its type
  /// parameters. The type arguments of an alias are mapped as what they are in
  /// what it stands for.
  TypeId mapParts(
    TypeId type,
    TypeId Function(TypeId) map, {
    TypeId Function(TypeId)? mapParameter,
    TypeId Function(TypeId)? mapBound,
  }) => switch (kind(type)) {
    .futureOr => futureOr(map(partOf(type))),
    .nullable => switch (map(partOf(type))) {
      final part when part == partOf(type) => type,
      final part => nullable(part),
    },
    .interface => interface(classOf(type), arguments(type).map(map).toList()),
    .function => _copy(
      shapeOf(type),
      map,
      mapParameter: mapParameter,
      mapBound: mapBound,
    ),
    .record => record(
      [for (var i = 0; i < positionalFields(type); i++) map(typeAt(type, i))],
      [
        for (var i = 0; i < namedFields(type); i++)
          namedField(type, i).withType(map(namedField(type, i).type)),
      ],
    ),
    .alias => _mapAlias(type, map, mapParameter ?? map, mapBound ?? map),
    _ => type,
  };
}

abstract final class _Rewriter(final Types types) {
  /// What stands in [type], which is [depth] function types with type
  /// parameters inside of the whole one.
  TypeId of(TypeId type, int depth) {
    if (!concerns(type, depth)) return type;
    switch (types.kind(type)) {
      case .variable || .bound:
        return leaf(type, depth);
      case .promoted:
        return promoted(type, depth);
      case .function when types.shapeOf(type).variableCount > 0:
        final shape = types.shapeOf(type);
        return types._copy(
          shape,
          (part) => of(part, depth + 1),
          bounds: [
            for (var i = 0; i < shape.variableCount; i++)
              _bound(shape.bound(i), depth + 1),
          ],
        );
      default:
        return types.mapParts(type, (part) => of(part, depth));
    }
  }

  /// A bound stays one that is written if it becomes `Object?`.
  TypeId _bound(TypeId bound, int depth) {
    final own = of(bound, depth);
    return own == types.unbounded && own != bound
        ? types.twiceNullable(own)
        : own;
  }

  bool concerns(TypeId type, int depth);
  TypeId leaf(TypeId type, int depth);

  /// A promotion says something of the type parameter alone, so it is over
  /// where that has another type.
  TypeId promoted(TypeId type, int depth) =>
      leaf(types.variable(types.variableOf(type)), depth);
}

final class _Substitution(
  super.types,
  final int _first,
  final List<TypeId> _arguments,
) extends _Rewriter {
  @override
  bool concerns(TypeId type, int depth) => types.isOpen(type);

  @override
  TypeId leaf(TypeId type, int depth) {
    if (types.kind(type) == .bound) return type;
    final index = types.variableOf(type).index - _first;
    if (index < 0 || index >= _arguments.length) return type;
    return types.deepen(_arguments[index], depth);
  }

  @override
  TypeId promoted(TypeId type, int depth) {
    final index = types.variableOf(type).index - _first;
    if (index >= 0 && index < _arguments.length) {
      return super.promoted(type, depth);
    }
    final known = of(types.promotionOf(type), depth);
    return types.promoted(types.variableOf(type), known);
  }
}

final class _Closing(super.types, final int _first, final int _count)
    extends _Rewriter {
  @override
  bool concerns(TypeId type, int depth) => types.isOpen(type);

  @override
  TypeId leaf(TypeId type, int depth) {
    if (types.kind(type) == .bound) return type;
    final index = types.variableOf(type).index - _first;
    return index < 0 || index >= _count ? type : types.bound(depth, index);
  }
}

final class _Opening(super.types, final List<TypeId> _arguments)
    extends _Rewriter {
  @override
  bool concerns(TypeId type, int depth) => types.looseness(type) > depth;

  @override
  TypeId leaf(TypeId type, int depth) {
    if (types.kind(type) != .bound) return type;
    final own = types.depthOf(type);
    if (own > depth) return types.bound(own - 1, types.indexOf(type));
    return own < depth
        ? type
        : types.deepen(_arguments[types.indexOf(type)], depth);
  }
}

/// Moves a type into [_by] more function types with type parameters.
final class _Deepening(super.types, final int _by) extends _Rewriter {
  @override
  bool concerns(TypeId type, int depth) => types.looseness(type) > depth;

  @override
  TypeId leaf(TypeId type, int depth) {
    if (types.kind(type) != .bound) return type;
    final own = types.depthOf(type);
    return own < depth ? type : types.bound(own + _by, types.indexOf(type));
  }
}
