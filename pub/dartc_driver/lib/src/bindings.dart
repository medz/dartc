part of '../dartc_driver.dart';

// A reentrant getter may use up to a quarter of Darwin ARM64's minimum
// 16 KiB pthread stack. This bounds its own use, not the caller's live stack.
const _initializerStackBytes = 4096;

extension _BindingPlan on ObjectPlan {
  /// Only nonthrowing integer operations may run before a binding is committed.
  void _checkInitializers(LibraryMir mir, TopLevelFunctionElement? entry) {
    if (mir.initializers.isEmpty) return;
    final roots = entry == null ? mir.exportRoots : [declarationOf(entry)];
    late final total = returningIntegerFunctions(_functions.values).total;
    for (final MapEntry(key: getter, value: init) in mir.initializers.entries) {
      final body = _functions[getter];
      final calls = _references(body?.callees ?? []);
      final recursiveFinal = init.isFinal && calls.contains(getter);
      if (body != null &&
          !recursiveFinal &&
          [getter, ...calls].every(
            (d) => _functions.containsKey(d) && mir.integerAbi.contains(d),
          )) {
        if (calls.isNotEmpty && !total.contains(getter)) {
          _recursiveInitializers[getter] = init;
        }
        continue;
      }
      final name = init.name;
      final reason = recursiveFinal
          ? 'reentrant initialization of final variable $name'
          : 'initializer of $name outside nonthrowing integer MIR';
      _rejectedInitializers[getter] = (init, reason);
    }
    final requested = _references(roots);
    for (final getter in _rejectedInitializers.keys) {
      if (requested.contains(getter)) _checkBinding(getter);
      _functions.remove(getter);
    }
    if (_recursiveInitializers.isNotEmpty) _checkSelectedReentry(roots);
  }

  /// A mixed caller with a proof needs only the value word, never a second
  /// copy of the variable. Unused readers get no storage or machine code.
  void _nameBoundReaders(LibraryMir mir) {
    for (final getter in [
      ..._rejectedInitializers.keys,
      ..._recursiveInitializers.keys,
    ]) {
      final reader = (
        library: getter.library,
        name: 'bound:${mir.initializers[getter]!.name}',
      );
      _boundReaders[getter] = reader;
      _functions[reader] = MirFunction(reader, [
        BasicBlock(0, [], [
          (0, ReadBinding((getter: getter, bound: false))),
        ], Return(0)),
      ]);
      symbols[reader] = 'ssa.${symbols.length}.${reader.name}';
    }
  }

  void _checkSelectedReentry(
    Iterable<Declaration> roots, {
    bool mixed = false,
  }) {
    for (final id in _references(roots)) {
      if (_recursiveInitializers[id] case final init?) {
        _checkReentry(id, init, mixed ? null : roots);
      }
    }
  }

  void _checkReentry(
    Declaration getter,
    BindingInitializer init,
    Iterable<Declaration>? roots,
  ) {
    final proof = checkInitializer(
      getter,
      _functions,
      _references([getter]),
      roots == null ? null : _writesBefore(roots, getter),
      stackBytes: _initializerStackBytes,
      frameBytes: _frameBound,
    );
    if (proof != .returns) {
      final limit = proof == .exceedsStack
          ? ' within $_initializerStackBytes bytes of native stack'
          : '';
      _refuse(init, 'unproven recursion in initializer of ${init.name}$limit');
    }
  }

  /// Count native values in both possible bodies, including inlined leaves,
  /// binding addresses and selects. Binding offsets do not change that count.
  int _frameBound(Declaration id) => _initializerFrames.putIfAbsent(id, () {
    int frame(MirFunction body) => integerFrameBound(
      body
          .lower(bindings: {for (final word in body.bindingWords) word: 0})
          .valueLimit,
    );
    final body = _functions[id]!;
    final plain = frame(body);
    final optimized = frame(
      _initializerLeaves.inline(body, maxValues: _maxMirValues).optimize(),
    );
    return plain > optimized ? plain : optimized;
  });

  /// An unknown caller may already have written any word before the first read.
  Set<BindingWord>? _writesBefore(
    Iterable<Declaration> roots,
    Declaration getter,
  ) {
    final writes = <BindingWord>{};
    for (final id in _references(roots, stopBefore: getter)) {
      final body = _functions[id];
      if (body == null) return null;
      for (final block in body.blocks) {
        for (final (_, op) in block.definitions) {
          if (op is Invoke) return null;
          if (op is WriteBinding) writes.add(op.word);
        }
      }
    }
    return writes;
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
