part of '../dartc_driver.dart';

/// Layout facts for calls across the two backends. The caller must keep
/// dispatch targets for classes instantiated only by its callees. Field
/// analyses must also include stores performed outside the caller.
typedef Bridge = ({
  Map<Declaration, String> symbols,
  Map<InterfaceElement, int> classTags,
  Map<String, Set<InterfaceElement>> creates,
  Set<FieldElement> stores,
  Map<String, List<TopLevelFunctionElement>> requires,
  Map<TopLevelFunctionElement, String> imports,
});

const Bridge noBridge = (
  symbols: {},
  classTags: {},
  creates: {},
  stores: {},
  requires: {},
  imports: {},
);

/// One entry can allocate instances needed for dispatch and call back
/// into other bodies. Resolve their identities while translating the
/// entry, but only retain them if the call survives optimization.
final class BridgeEffects<C, F>(
  Bridge bridge,
  String symbol,
  C Function(InterfaceElement) createdClass,
  F? Function(TopLevelFunctionElement) functionOf,
) {
  final List<C> _classes = [
    for (final c in bridge.creates[symbol] ?? const <InterfaceElement>{})
      createdClass(c),
  ];
  final List<F> _functions = [
    for (final f
        in bridge.requires[symbol] ?? const <TopLevelFunctionElement>[])
      functionOf(f)!,
  ];

  void require(void Function(C) instantiate, void Function(F) need) {
    _classes.forEach(instantiate);
    _functions.forEach(need);
  }
}

extension on ObjectPlan {
  Bridge _interface() {
    final byTag = {for (final e in _classTags.entries) e.value: e.key};
    final creates = <String, Set<InterfaceElement>>{};
    final stores = <FieldElement>{};
    final tags = <InterfaceElement, int>{};
    final entries = <Declaration, String>{};
    final requires = <String, List<TopLevelFunctionElement>>{};
    final imports = <TopLevelFunctionElement, String>{};
    if (parallel.maximum != 0) entries[moveMemory] = _serviceSymbol(moveMemory);
    for (final id in _bridgeEntries) {
      final symbol = symbols[id]!;
      final reachable = _references(_bridge, [id]);
      final bodies = reachable.map((d) => _bridge[d]).nonNulls;
      final layouts = _heapLayouts(bodies, _layouts);
      if (!layouts.keys.every(byTag.containsKey)) continue;
      entries[declarationOf(_declarations[id]!)] = symbol;
      if (layouts.isNotEmpty) {
        creates[symbol] = {for (final tag in layouts.keys) byTag[tag]!};
        for (final tag in layouts.keys) {
          tags[byTag[tag]!] = tag;
        }
      }
      if (bodies.any(_readsTags)) tags.addAll(_classTags);
      for (final callee in reachable) {
        if (_code.imports[callee] case final name?) {
          final target = _managedCalls[callee]!;
          imports[target] = name;
          (requires[symbol] ??= []).add(target);
        }
        if (_stores[_declarations[callee]] case final fields?) {
          stores.addAll(fields);
        }
      }
    }
    return (
      symbols: entries,
      classTags: tags,
      creates: creates,
      stores: stores,
      requires: requires,
      imports: imports,
    );
  }
}

final _managedFrames = _heapFrameBounds(mixed: true);

/// A managed caller can have a bounded stack without being a worker. Use
/// the proven depths of scalar loops as leaves in its ordinary call tree.
/// Only the scalar analysis can make a body eligible for a worker.
Set<Declaration> _boundedBridge(
  Map<Declaration, MirFunction> prepared,
  Set<Declaration> scalars,
  Iterable<Declaration> guarded, {
  Map<Declaration, MirFunction>? plan,
  int dispatch = 0,
}) {
  final calls = _heapCalls(prepared, imports: guarded);
  MirFunction code(MirFunction f) => plan?[f.declaration] ?? f;
  int frame(MirFunction f) => _nativeFrame(code(f), calls);
  int batch(MirFunction f) => identical(f, code(f)) ? 0 : dispatch;
  final work = scalarWork(
    prepared.values,
    scalars: scalars,
    frameBytes: (f) => frame(f) + batch(f),
  );
  final others = prepared.values.where(
    (b) =>
        !work.containsKey(b.declaration) &&
        b.blocks.every(
          (block) =>
              block.definitions.every((d) => isNonthrowingScalarOp(d.$2)),
        ),
  );
  return _integerReturns(
    others,
    frameBytes: (id) => frame(prepared[id]!),
    serviceFrames: (id) {
      final body = prepared[id]!;
      final heap = _allocates(body)
          ? _managedFrames[allocateObject]!
          : _usesHeap(body)
          ? _managedFrames[rememberStore]!
          : 0;
      final extra = batch(body);
      if (extra == 0) return heap;
      return ownerCallBound(heap, extra, [
        for (final target in body.callees) ?work[target]?.stackBytes,
      ]);
    },
    knownStackFrames: {
      // A call through a checked entry ends this chain of unchecked frames.
      for (final id in guarded) id: 0,
      for (final MapEntry(:key, :value) in work.entries) key: value.stackBytes,
    },
  ).boundedStack..addAll([
    for (final MapEntry(:key, :value) in work.entries)
      if (value.stackBytes <= _uncheckedStackBytes) key,
  ]);
}

/// Selects bridge bodies after the mixed caller has eliminated unused calls.
/// The source resolver and the rest of its compilation plan can be released
/// before the caller starts generating machine code.
final class BridgeCompiler._(
  final _Codegen _code,
  final Map<Declaration, MirFunction> _bodies,
  final Iterable<Declaration> _entries,
  final Map<Declaration, String> _symbols,
  final Map<Declaration, String> _imports,
  final bool _executable,
) {
  CompiledCode compile(
    Iterable<String> names, {
    SsaCodeContract? contract,
    Iterable<Relocation> callers = const [],
    bool everyAllocation = false,
    Map<String, int> isolated = const {},
  }) {
    final imports = names.toSet();
    final roots = _entries.where((id) => imports.contains(_code.symbols[id]));
    final bodies = _reachable(_bodies, roots);
    final result = _code._compile(
      roots,
      bodies,
      isolated: isolated,
      heapCalls: _heapCalls(bodies, imports: _code.imports.keys),
      persistent: _executable,
      everyAllocation: everyAllocation,
      contract: contract,
      checkBridgeStack: true,
      transfers: imports.contains(_serviceSymbol(moveMemory)),
    );
    // The declared entry can differ from a local specialization of it.
    contract?._checkBodies(
      _symbols,
      result.fragments,
      _code.symbols,
      imported: _imports,
      callers: callers,
    );
    return result;
  }
}
