import 'ids.dart';
import 'rewriting.dart';
import 'types.dart';

/// The type arguments that a type has where a program leaves them out, from
/// the [bounds] of its type parameters, which start with [first]. One without
/// a bound has `dynamic` here.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/archive/feature-specifications/instantiate-to-bound.md#L189-L268)
List<TypeId> defaultArguments(
  Types types,
  VariableId first,
  List<TypeId> bounds,
) {
  final values = [...bounds], count = bounds.length;
  while (true) {
    final uses = [
      for (final value in values) _variablesIn(types, value, first, count),
    ];
    if (uses.every((used) => used.isEmpty)) return values;
    final reached = _closure(uses);
    final inCycle = {
      for (var i = 0; i < count; i++)
        if (reached[i].contains(i)) i,
    };
    if (inCycle.isNotEmpty) {
      for (final i in inCycle) {
        final cycle = {
          for (final j in reached[i])
            if (reached[j].contains(i)) j,
        };
        values[i] = _replace(types, values[i], first, {
          for (final j in cycle) j: TypeId.dynamicType,
        });
      }
    } else {
      final used = {for (final some in uses) ...some}.toList()..sort();
      final j = used.firstWhere((j) => uses[j].isEmpty);
      for (var i = 0; i < count; i++) {
        values[i] = _replace(types, values[i], first, {j: values[j]});
      }
    }
  }
}

List<Set<int>> _closure(List<Set<int>> uses) {
  final reached = [
    for (final used in uses) {...used},
  ];
  for (var middle = 0; middle < uses.length; middle++) {
    for (final from in reached) {
      if (from.contains(middle)) from.addAll({...reached[middle]});
    }
  }
  return reached;
}

/// Which of the [count] type parameters from [first] on are in [type].
Set<int> _variablesIn(Types types, TypeId type, VariableId first, int count) {
  final found = <int>{};
  void see(TypeId type) {
    if (!types.isOpen(type)) return;
    if (types.kind(type) == .variable) {
      final index = types.variableOf(type).index - first.index;
      if (index >= 0 && index < count) found.add(index);
    } else {
      types.mapParts(type, (part) {
        see(part);
        return part;
      });
    }
  }

  see(type);
  return found;
}

/// [type] with the [values] in the place of the type parameters, by their
/// index. Where the type of a parameter is one, it is `Never` instead.
TypeId _replace(
  Types types,
  TypeId type,
  VariableId first,
  Map<int, TypeId> values,
) {
  TypeId replace(TypeId type, {required bool isParameter}) {
    if (!types.isOpen(type)) return type;
    if (types.kind(type) == .variable) {
      final value = values[types.variableOf(type).index - first.index];
      return value == null || !isParameter ? value ?? type : TypeId.never;
    }
    return types.mapParts(
      type,
      (part) => replace(part, isParameter: isParameter),
      mapParameter: (part) => replace(part, isParameter: !isParameter),
    );
  }

  return replace(type, isParameter: false);
}
