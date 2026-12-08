part of '../dartc_driver.dart';

extension _BindingPlan on ObjectPlan {
  /// Only nonthrowing integer operations may run before a binding is committed.
  void _checkInitializers(
    LibraryMir mir,
    TopLevelFunctionElement? entry,
    bool strict,
  ) {
    if (mir.initializers.isEmpty) return;
    final reached = _references(
      entry == null ? mir.exportRoots : [declarationOf(entry)],
    );
    final requested = {
      ...reached,
      for (final id in reached)
        for (final word
            in _functions[id]?.bindingWords ?? const <BindingWord>[])
          word.getter,
    };
    final rejected = <Declaration>{};
    for (final MapEntry(key: getter, value: init) in mir.initializers.entries) {
      final body = _functions[getter];
      final calls = _references(body?.callees ?? []);
      final recursiveFinal = init.isFinal && calls.contains(getter);
      if (body != null &&
          !recursiveFinal &&
          [getter, ...calls].every(
            (d) => _functions.containsKey(d) && mir.integerAbi.contains(d),
          )) {
        continue;
      }
      rejected.add(getter);
      if (!strict) continue;
      final name = init.name;
      final reason = recursiveFinal
          ? 'reentrant initialization of final variable $name'
          : 'initializer of $name outside nonthrowing integer MIR';
      final message = 'Not supported yet: $reason.';
      _rejectedInitializers[getter] = (init, message);
      if (requested.contains(getter)) checkBinding(getter);
    }
    rejected.forEach(_functions.remove);
  }

  Map<BindingWord, int> _bindingsFor(Iterable<Declaration> roots) {
    final offsets = <BindingWord, int>{};
    for (final id in _references(roots)) {
      for (final word
          in _functions[id]?.bindingWords ?? const <BindingWord>[]) {
        offsets.putIfAbsent(word, () => 8 * offsets.length);
      }
    }
    return offsets;
  }
}

/// The binding layout shared by the two compilers for one mixed artifact.
final class MixedBindings(
  final ObjectPlan _plan, {
  final bool includesExports = false,
}) {
  late final Map<BindingWord, int> _offsets;

  /// Reserves the prefix of each isolate's storage before its spawn template
  /// is made. The optimized mixed caller supplies its surviving SSA calls.
  int reserve(Iterable<String> calls) {
    _offsets = _plan._bindingsFor([
      if (includesExports) ..._plan.exports.keys,
      ..._plan.referencedBy(calls),
    ]);
    return 8 * _offsets.length;
  }
}
