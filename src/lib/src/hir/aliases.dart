import 'block.dart';
import 'value.dart';

/// The parameters of [blocks] that always have the same value, and those.
///
/// All [blocks] are reachable.
Map<HirParameter, HirValue> findAliases(Iterable<HirBlock> blocks) {
  final given = <HirParameter, List<HirValue>>{};
  final mixed = <HirParameter>{};
  for (final block in blocks) {
    final end = block.terminator!;
    for (final edge in end.edges) {
      final parameters = edge.target.parameters;
      if (parameters.isEmpty) continue;
      final implicit = end.implicit(edge).length;
      for (var i = 0; i < implicit; i++) {
        mixed.add(parameters[i]);
      }
      final arguments = edge.arguments;
      for (var i = 0; i < arguments.length; i++) {
        (given[parameters[implicit + i]] ??= []).add(arguments[i]);
      }
    }
  }
  if (given.isEmpty) return const {};
  final aliases = <HirParameter, HirValue>{};
  HirValue resolve(HirValue value) {
    final next = aliases[value];
    return next == null ? value : resolve(next);
  }

  bool changed;
  do {
    changed = false;
    given.forEach((parameter, arguments) {
      if (mixed.contains(parameter) || aliases.containsKey(parameter)) return;
      HirValue? only;
      for (final argument in arguments) {
        final value = resolve(argument);
        if (identical(value, parameter) || identical(value, only)) continue;
        if (only != null) return;
        only = value;
      }
      if (only == null) return;
      aliases[parameter] = only;
      changed = true;
    });
  } while (changed);
  return {for (final key in aliases.keys) key: resolve(key)};
}
