part of '../dartc_driver.dart';

/// Classes instantiated and Dart callees required by one public function.
typedef DartEntry = ({
  String symbol,
  List<InterfaceElement> creates,
  List<TopLevelFunctionElement> calls,
});

/// A separately compiled Dart library. Only `emit` is needed after its
/// caller has resolved the declarations and chosen the live imports.
typedef DartLibrary = ({
  Map<Declaration, DartEntry> entries,
  Map<InterfaceElement, int> classTags,
  Set<FieldElement> stores,
  Map<TopLevelFunctionElement, String> imports,
  EmitDart emit,
});

typedef EmitDart = Future<CompiledCode> Function(
  TextSection callers, {
  required Map<String, int> isolated,
  required bool everyAllocation,
  SsaCodeContract? contract,
});

extension DartLinkage on ObjectPlan {
  /// Prepare functions whose callers own binding storage and check the
  /// stack. Only bounded call trees may be entered without another check.
  Future<DartLibrary> open() async {
    if (entry != null) await _accept(_mir.library());
    final candidates = placeInstances({
      for (final e in _functions.entries)
        if (e.value.bindingWords.isEmpty) e.key: e.value,
    });
    final prepared = _code._prepare(candidates.keys, candidates, closed: false);
    final names = <TopLevelFunctionElement, String>{};
    for (final MapEntry(key: id, value: target) in _mir.managedCalls.entries) {
      if (!_functions.containsKey(id) &&
          !_functions.containsKey(declarationOf(target))) {
        _code.imports[id] = names.putIfAbsent(
          target,
          () => 'dart.import.${names.length}.${target.name}',
        );
      }
    }
    final bounded = _boundedEntries(
      prepared,
      _code._scalars,
      _code.imports.keys,
    );
    prepared.removeWhere((id, _) => !bounded.contains(id));
    final library = _exports(prepared);
    _functions.clear();
    return library;
  }

  DartLibrary _exports(Map<Declaration, MirFunction> prepared) {
    final byTag = {for (final e in _mir.classTags.entries) e.value: e.key};
    final tags = <InterfaceElement, int>{};
    final entries = <Declaration, DartEntry>{};
    final imports = <TopLevelFunctionElement, String>{};
    final roots = <String, Declaration>{};
    if (parallel.maximum != 0) {
      entries[moveMemory] = (
        symbol: _serviceSymbol(moveMemory),
        creates: const [],
        calls: const [],
      );
    }
    for (final MapEntry(key: id, value: body) in prepared.entries) {
      if (!_mir.callable(body)) continue;
      final reachable = _references(prepared, [id]);
      final bodies = reachable.map((d) => prepared[d]).nonNulls;
      final layouts = _heapLayouts(bodies, _mir.layouts);
      if (!layouts.keys.every(byTag.containsKey)) continue;
      for (final tag in layouts.keys) {
        tags[byTag[tag]!] = tag;
      }
      if (bodies.any(_readsTags)) tags.addAll(_mir.classTags);
      final calls = <TopLevelFunctionElement>[];
      for (final callee in reachable) {
        if (_code.imports[callee] case final symbol?) {
          final target = _mir.managedCalls[callee]!;
          imports[target] = symbol;
          calls.add(target);
        }
      }
      final symbol = _code.symbols[id]!;
      roots[symbol] = id;
      entries[declarationOf(_mir.declarations[id]!)] = (
        symbol: symbol,
        creates: [for (final tag in layouts.keys) byTag[tag]!],
        calls: calls,
      );
    }
    // A store survives inlining even when its constructor no longer has
    // a call site. Follow the original callees for source-level effects.
    return (
      entries: entries,
      classTags: tags,
      stores: {
        for (final id in _references(_functions, roots.values))
          ...?_mir.stores[_mir.declarations[id]],
      },
      imports: imports,
      emit: _code._emitDart(
        _reachable(prepared, roots.values),
        roots,
        {for (final e in entries.entries) e.key: e.value.symbol},
        {for (final e in imports.entries) declarationOf(e.key): e.value},
        persistent: entry != null,
      ),
    );
  }
}

extension on _Codegen {
  /// This closure captures native symbols and prepared MIR only.
  EmitDart _emitDart(
    Map<Declaration, MirFunction> bodies,
    Map<String, Declaration> entries,
    Map<Declaration, String> aliases,
    Map<Declaration, String> imported, {
    required bool persistent,
  }) =>
      (callers, {required isolated, required everyAllocation, contract}) async {
        final roots = <Declaration>{};
        final move = _serviceSymbol(moveMemory);
        var transfers = false;
        for (final r in callers.relocations) {
          if (entries[r.symbol] case final id?) roots.add(id);
          if (r.symbol == move) transfers = true;
        }
        final live = _references(bodies, roots);
        bodies.removeWhere((id, _) => !live.contains(id));
        final (code, _, _) = await _compile(
          roots,
          bodies,
          isolated: isolated,
          usesHeap: true,
          persistent: persistent,
          everyAllocation: everyAllocation,
          contract: contract,
          open: true,
          transfers: transfers,
        );
        contract?._checkBodies(
          aliases,
          code.fragments,
          symbols,
          imported: imported,
          callers: callers.relocations,
        );
        return code;
      };
}

/// A managed caller can have a bounded stack without being a worker. Use
/// the proven depths of scalar loops as leaves in its ordinary call tree.
/// Only the scalar analysis can make a body eligible for a worker.
Set<Declaration> _boundedEntries(
  Map<Declaration, MirFunction> prepared,
  Set<Declaration> scalars,
  Iterable<Declaration> guarded, {
  Map<Declaration, MirFunction>? plan,
  int dispatch = 0,
}) {
  final calls = _heapCalls(prepared, imports: guarded);
  MirFunction code(MirFunction f) => plan?[f.declaration] ?? f;
  _Frame frame(MirFunction f) => _nativeFrame(code(f), calls);
  int batch(MirFunction f) => identical(f, code(f)) ? 0 : dispatch;
  final work = scalarWork(
    prepared.values,
    scalars: scalars,
    frameBytes: (f) => frame(f).own + batch(f),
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
    frame: (id) {
      final body = prepared[id]!, size = frame(body);
      final extra = batch(body);
      if (extra == 0) return size;
      return (
        own: size.own,
        service: ownerCallBound(size.service, extra, [
          for (final target in body.callees) ?work[target]?.stackBytes,
        ]),
      );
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
