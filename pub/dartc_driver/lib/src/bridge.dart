part of '../dartc_driver.dart';

/// Classes instantiated and Dart callees required by one public function.
final class DartEntry._(
  final String symbol, {
  final List<InterfaceElement> creates = const [],
  final List<ExecutableElement> calls = const [],
  final Set<TopLevelVariableElement> bindings = const {},
  final bool boxesIntegers = false,
});

/// A separately compiled Dart library. Only `emit` is needed after its
/// caller has resolved the declarations and chosen the live imports.
typedef DartLibrary = ({
  Map<ExecutableElement, DartEntry> entries,
  DartEntry? transfer,
  Map<InterfaceElement, int> classTags,
  Set<FieldElement> stores,
  Map<ExecutableElement, String> imports,
  Map<TopLevelVariableElement, DartBinding> bindings,
  EmitDart emit,
});

/// The owner lays out a single copy of each reachable integer per isolate.
/// Only the final offsets, never the source elements, reach code generation.
final class DartBinding._(
  final int? initial,
  final Declaration _getter,
  final Map<BindingWord, int> _offsets,
) {
  void valueAt(int offset) =>
      _offsets[(getter: _getter, bound: false)] = offset;
  void flagAt(int offset) => _offsets[(getter: _getter, bound: true)] = offset;
}

final class EmitDart._(
  final NativeCalls? Function(ManagedHeap? Function(), Map<String, int>) sites,
  final _CompileDart call,
);

typedef _CompileDart = Future<CompiledCode> Function(
  TextSection callers, {
  required Map<String, int> isolated,
  required ManagedHeap? heap,
  SsaCodeContract? contract,
});

extension DartLinkage on ObjectPlan {
  /// Prepare functions whose callers own binding storage and check the
  /// stack. Only bounded call trees may be entered without another check.
  Future<DartLibrary> open() async {
    if (_mir.entry != null) {
      // The shared entry ABI cannot inspect closed-program tags. Retain
      // the representation-independent specializations in this queue.
      _functions.removeWhere((id, _) => !_mir.sharedBody(id));
      await _accept(_mir.library());
    }
    final available = _openBodies();
    final prepared = placeInstances(
      _code.simplifies ? _exposeMembers(available, closed: false) : available,
    );
    _code._prepare(prepared.keys, prepared, closed: false);
    final calls = _imports(prepared);
    final bounded = _boundedEntries(
      prepared,
      _code._scalars,
      _code.imports.keys,
    );
    prepared.removeWhere((id, _) => !bounded.contains(id));
    final library = _exports(prepared, calls);
    _functions.clear();
    return library;
  }

  /// Outward calls end our knowledge of the heap, the stack and exceptions.
  /// Establish these edges before placing objects or inlining any bodies.
  Map<Declaration, MirFunction> _openBodies() {
    final bodies = {..._functions};
    bodies.removeWhere(
      (_, body) => body.bindingWords.any(
        (word) => _mir.initializers[word.getter]!.variable.isLate,
      ),
    );
    bodies.updateAll((_, body) => _mir.openEffects(body));
    if (_mir.guarded.isNotEmpty || _mir.typedGuards.isNotEmpty) {
      // A catch may have no explicit handler in MIR because its protected
      // calls were proved not to throw. That proof cannot use imports.
      final bounded = _integerReturns(
        bodies.values,
        frame: _IntegerFrames(bodies).at,
        knownStackFrames: const {},
      ).boundedStack;
      bodies.removeWhere(
        (id, _) =>
            (_mir.guarded.contains(id) || _mir.typedGuards.contains(id)) &&
            !bounded.contains(id),
      );
    }
    final callers = <Declaration, List<Declaration>>{};
    final excluded = <Declaration>[];
    for (final body in bodies.values) {
      for (final block in body.blocks) {
        for (final (_, op) in block.definitions) {
          if (!isNonthrowingScalarOp(op)) excluded.add(body.declaration);
          if (op is! StaticCall || _import(op) != null) continue;
          (callers[op.target] ??= []).add(body.declaration);
          if (!bodies.containsKey(op.target)) excluded.add(body.declaration);
        }
      }
    }
    // Losing a private callee loses its users. Public calls can still enter
    // the other compiler. Each body leaves the graph at most once.
    while (excluded.isNotEmpty) {
      final id = excluded.removeLast();
      if (bodies.remove(id) != null) excluded.addAll(callers[id] ?? const []);
    }
    return bodies;
  }

  ExecutableElement? _import(StaticCall call) =>
      _fits(call.arguments.length, call.signature)
      ? _mir.targetOf(call.target)
      : null;

  /// Only imports that survive inlining need a symbol. Specializations with
  /// the same public declaration call a single external entry.
  Map<Declaration, ExecutableElement> _imports(
    Map<Declaration, MirFunction> prepared,
  ) {
    final names = <ExecutableElement, String>{};
    final calls = <Declaration, ExecutableElement>{};
    final local = prepared.keys.map(_mir.entryOf).nonNulls.toSet();
    for (final body in prepared.values) {
      for (final block in body.blocks) {
        for (final (_, op) in block.definitions) {
          if (op is! StaticCall ||
              prepared.containsKey(op.target) ||
              calls.containsKey(op.target)) {
            continue;
          }
          final target = _import(op);
          if (target == null || local.contains(target)) continue;
          calls[op.target] = target;
          _code.symbols.remove(op.target);
          _code.imports[op.target] = names.putIfAbsent(
            target,
            () => 'dart.import.${names.length}.${target.name}',
          );
        }
      }
    }
    return calls;
  }

  DartLibrary _exports(
    Map<Declaration, MirFunction> prepared,
    Map<Declaration, ExecutableElement> targets,
  ) {
    final byTag = {for (final e in _mir.classTags.entries) e.value: e.key};
    final tags = <InterfaceElement, int>{};
    final entries = <ExecutableElement, DartEntry>{};
    final imports = <ExecutableElement, String>{};
    final bindings = <TopLevelVariableElement, DartBinding>{};
    final offsets = <BindingWord, int>{};
    final roots = <String, Declaration>{};
    final transfer = _code.parallel.maximum == 0
        ? null
        : DartEntry._(_serviceSymbol(moveMemory));
    for (final id in prepared.keys) {
      final entry = _mir.entryOf(id);
      if (entry == null) continue;
      final reachable = _references(prepared, [id]);
      final bodies = reachable.map((d) => prepared[d]).nonNulls;
      final layouts = _heapLayouts(bodies, _mir.layouts);
      final boxesIntegers = layouts.remove(_mir.integerTag) != null;
      if (!layouts.keys.every(byTag.containsKey)) continue;
      for (final tag in layouts.keys) {
        tags[byTag[tag]!] = tag;
      }
      if (bodies.any(_readsTags)) tags.addAll(_mir.classTags);
      final calls = <ExecutableElement>[];
      for (final callee in reachable) {
        if (_code.imports[callee] case final symbol?) {
          final target = targets[callee]!;
          imports[target] = symbol;
          calls.add(target);
        }
      }
      final symbol = _code.symbols[id]!;
      roots[symbol] = id;
      final variables = <TopLevelVariableElement>{};
      for (final word in bodies.expand((body) => body.bindingWords)) {
        final init = _mir.initializers[word.getter]!;
        variables.add(init.variable);
        bindings[init.variable] ??= DartBinding._(
          init.constant,
          word.getter,
          offsets,
        );
      }
      entries[entry] = DartEntry._(
        symbol,
        creates: [for (final tag in layouts.keys) byTag[tag]!],
        calls: calls,
        bindings: variables,
        boxesIntegers: boxesIntegers,
      );
    }
    // A store survives inlining even when its constructor no longer has
    // a call site. Follow the original callees for source-level effects.
    return (
      entries: entries,
      transfer: transfer,
      classTags: tags,
      stores: {
        for (final id in _references(_functions, roots.values))
          ...?_mir.stores[_mir.declarations[id]],
      },
      imports: imports,
      bindings: bindings,
      emit: _code._emitDart(
        _reachable(prepared, roots.values),
        roots,
        {
          for (final e in entries.entries) declarationOf(e.key): e.value.symbol,
          if (transfer != null) moveMemory: transfer.symbol,
        },
        {for (final e in imports.entries) declarationOf(e.key): e.value},
        offsets,
        _mir.integerTag,
        persistent: _mir.entry != null,
      ),
    );
  }
}

extension on _Codegen {
  /// An imported body may call straight back into an SSA leaf. Only an
  /// entry with no user in SSA can disappear with its single external call.
  NativeCalls? _sites(
    Map<Declaration, MirFunction> bodies,
    Map<String, Declaration> entries,
    Iterable<String> callers,
    ManagedHeap? Function() heap,
    Map<String, int> isolated,
  ) {
    if (!simplifies || callers.isEmpty) return null;
    final called = {for (final f in bodies.values) ...f.callees};
    Uint8List? emit(LirFunction lir, {Declaration? fallback}) {
      final code = switch (target.architecture) {
        .arm64 => inlineFragment(lir, isolated),
        .x64 => x64.inlineFragment(lir, isolated),
      };
      if (code == null || code.code.isEmpty) return null;
      // A failed reservation must fall through to the original call.
      // The continuation and its stack map stay with that call.
      if (fallback != null && code.relocations.length != 1) return null;
      final placed = fallback == null ? code : code.before(fallback.name);
      return placed.relocations.isEmpty ? placed.code : null;
    }

    Uint8List? body(String symbol) {
      final id = entries[symbol];
      if (id == null || called.contains(id)) return null;
      final f = bodies[id]!;
      if (!isLeafExpression(f)) return null;
      _verifyMir(f, .functionOptimization, closed: true);
      final lir = f.lower();
      if (_signatures case final arities?) verifyLir(lir, arities);
      return emit(lir);
    }

    final claims = <(int, int), Uint8List?>{};
    Uint8List? guard(int bytes, int written) =>
        claims.putIfAbsent((bytes, written), () {
          // The owner finishes laying out the isolate while emitting bodies.
          // Resolve both the cursor and its collection policy at final layout.
          if (!isolated.containsKey(heapState)) return null;
          final claim = heap()?._plan.claim(bytes, written);
          if (claim == null) return null;
          if (_signatures != null) verifyLir(claim, {allocateInitialized: 2});
          return emit(claim, fallback: allocateInitialized);
        });
    return NativeCalls(
      callers.toSet(),
      body,
      reservation: (
        symbol: HeapEntry.reserve.symbol,
        payload: heapFormat.offsetOf(0),
        guard: guard,
      ),
    );
  }

  /// This closure captures native symbols and prepared MIR only.
  EmitDart _emitDart(
    Map<Declaration, MirFunction> bodies,
    Map<String, Declaration> entries,
    Map<Declaration, String> aliases,
    Map<Declaration, String> imported,
    Map<BindingWord, int> offsets,
    int integerTag, {
    required bool persistent,
  }) {
    return EmitDart._(
      (heap, isolated) =>
          _sites(bodies, entries, imported.values, heap, isolated),
      (callers, {required isolated, required heap, contract}) async {
        final roots = <Declaration>{};
        final move = _serviceSymbol(moveMemory);
        var transfers = false;
        for (final r in callers.relocations) {
          if (entries[r.symbol] case final id?) roots.add(id);
          if (r.symbol == move) transfers = true;
        }
        final live = _references(bodies, roots);
        bodies.removeWhere((id, _) => !live.contains(id));
        bodies.updateAll(
          (_, body) => _placeIntegerTag(body, integerTag, heap?.integerTag),
        );
        final (code, _, _) = await _compile(
          roots,
          bodies,
          isolated: isolated,
          bindings: offsets,
          usesHeap: true,
          persistent: persistent,
          everyAllocation: heap?.everyAllocation ?? false,
          contract: contract,
          open: true,
          transfers: transfers,
        );
        contract?._checkBodies(
          aliases,
          code.fragments,
          symbols,
          imported: imported,
          callers: callers,
        );
        return code;
      },
    );
  }
}

bool _matches(Uint8List text, int pc, Uint8List bytes) {
  for (final (i, byte) in bytes.indexed) {
    if (text[pc + i] != byte) return false;
  }
  return true;
}

/// Class IDs for library-owned values are assigned by the final layout.
/// Preserve the MIR of every body that does not create one.
MirFunction _placeIntegerTag(MirFunction body, int from, int? to) {
  if (from == to ||
      !body.blocks.any(
        (b) => b.definitions.any(
          (d) => d.$2 is NewInstance && (d.$2 as NewInstance).classTag == from,
        ),
      )) {
    return body;
  }
  MirOp bind(MirOp op) => op is NewInstance && op.classTag == from
      ? NewInstance(to!, op.fields, storage: op.storage)
      : op;
  return body.withBlocks([
    for (final b in body.blocks)
      BasicBlock(
        b.id,
        b.parameters,
        [for (final (id, op) in b.definitions) (id, bind(op))],
        b.end,
        cold: b.cold,
      ),
  ]);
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
    frameBytes: (f) {
      // Arithmetic services have native frames but no MIR callee edge.
      final size = frame(f);
      return size.own + size.service + batch(f);
    },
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
