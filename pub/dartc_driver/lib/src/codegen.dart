part of '../dartc_driver.dart';

// Objects and text that die with a call can use this much of its frame.
const _frameStorage = 4096;

/// Only scalar metadata and MIR survive into code generation. In particular
/// this state never holds an analyzer element or a source unit.
final class _Codegen(
  final Target target,

  /// The threads that share the work of a loop. The code of one isolate has
  /// them to itself.
  var ({int resident, int? maximum}) parallel, {
  required final bool simplifies,
}) {
  final symbols = <Declaration, String>{
    uncaughtObject: _serviceSymbol(uncaughtObject),
  };
  final _literals = <StringData, String>{};
  Map<String, ConstantData> constants = const {};
  GeneralTags? general;

  /// The references in the objects of each class, by tag.
  Map<int, InstanceEdges> edges = const {};

  /// The words that variables hold before the program starts.
  Map<Declaration, List<({int bits, String? reference})>> initial = const {};

  /// Whether C calls functions through handles.
  bool servesHandles = false;

  /// The names that a stack trace shows, and the function that the addresses
  /// count from.
  ({Declaration? base, Map<Declaration, String> names})? labels;
  final _scalars = <Declaration>{};

  /// The function at each place of the tables that code reads, by symbol.
  final _tables = <String, Map<int, String>>{};
  late final Map<Declaration, int>? _signatures;
  late final _Assets _assets = _Assets(_signatures);

  this {
    // Every compilation with asserts on checks its SSA, as tests do.
    var verifies = false;
    assert(verifies = true);
    _signatures = verifies
        ? {
            ...libraryServices,
            _waitToPublish: 1,
            ...threadImports(host: _host, adaptive: false),
            throwObject: 1,
            suspendNative: 1,
            threadValue: 1,
            resumeNative: 1,
            currentThread: 0,
            if (target.kernel == .linux) ...{
              systemThreadId: 0,
              ...linuxEntryCalls,
            },
            sameThread: 2,
            decimalLine: 1,
            decimalText: 2,
            moveBytes: 3,
            runRanges: 4,
            divideTrips: 3,
            fillBytes: 3,
            ...isolateCalls,
          }
        : null;
  }

  /// Takes over what emission needs of the [front] end besides the bodies.
  void _take(_Front front) {
    general = front.generalTags;
    constants = .of(front.constants);
    labels = front.labels;
    edges = front.layouts;
    servesHandles = front.servesHandles;
    initial = front.initial;
  }

  void _verifyMir(
    MirFunction body,
    SsaPhase phase, {
    bool structured = false,
    bool closed = false,
  }) {
    if (_signatures case final signatures?) {
      verifyMir(
        body,
        phase,
        signatures,
        structured: structured,
        closed: closed,
      );
    }
  }

  void _verifyPrepared(Iterable<MirFunction> bodies) {
    for (final body in bodies) {
      _verifyMir(body, .functionOptimization, closed: true);
    }
  }

  String _literal(StringData data) =>
      _literals.putIfAbsent(data, () => 'dartc.string.${_literals.length}');

  /// Takes the tables out of [bodies], whose code only names them.
  void _placeTables(
    Map<Declaration, MirFunction> bodies,
    String Function(Declaration) symbol,
  ) => bodies.removeWhere((id, body) {
    final table = FunctionTable.of(body);
    if (table == null) return false;
    _tables[symbol(id)] = {
      for (final (i, place) in table.places.indexed)
        place: symbol(table.targets[i]),
    };
    return true;
  });

  Map<Declaration, int>? _entryArities(
    Map<Declaration, int>? base,
    Map<Declaration, CEntry> entered,
  ) => base == null || entered.isEmpty
      ? base
      : {
          ...base,
          for (final MapEntry(:key, :value) in entered.entries)
            if (value.prototype case final p?) key: p.arity,
        };

  String Function(Declaration) _resolver(
    Set<String> libraries,
    _ExportPlan? exports, {
    required bool transfers,
  }) => (id) {
    if (transfers && id == moveBytes) return _serviceSymbol(moveMemory);
    if (_isService(id)) {
      final name = exports?.service(id) ?? _serviceSymbol(id);
      libraries.add(name);
      return name;
    }
    return symbols[id] ?? _serviceSymbol(id);
  };

  List<Fragment> Function(LirFunction) _emitter(
    Map<Declaration, int>? legal,
    InitialGrant? grant,
    String Function(Declaration) symbol,
    bool hostLinked,
    bool frameRoots,
    IsolateLayout? isolates,
  ) => (lir) {
    if (legal != null) verifyLir(lir, legal);
    grant?.inspect(lir);
    final fragments = emitProgramFunction(
      target,
      lir,
      symbol(lir.declaration),
      symbol,
      isolated: isolates?.offsets ?? const {},
      hostLinked: hostLinked,
      frameRoots: frameRoots,
    );
    assert(
      !frameRoots ||
          fragments.every(
            (f) => f.safepoints.every((p) => p.registers.isEmpty),
          ),
    );
    return fragments;
  };

  /// SSE2 has only the order of narrow numbers with a sign.
  LaneOrders get _laneOrders => target.architecture == .arm64
      ? (words: true, unsigned: true)
      : (words: false, unsigned: false);

  void _settleLoops(Map<Declaration, MirFunction> bodies) {
    bodies.updateAll((_, body) => body.settleLoops());
    _verifyPrepared(bodies.values);
  }

  /// How each body becomes words. [division] shares its loops unless one of
  /// the threads can run it.
  LirFunction Function(MirFunction) _lowering({
    required String Function(Declaration) symbol,
    required HeapCalls heapCalls,
    required LoweringPlan? inputs,
    required CallbackThread thread,
    required Map<BindingWord, int> bindings,
    required bool needsClassTags,
    required bool everyAllocation,
    required Map<Declaration, CEntry> entered,
    required _ExportPlan? exports,
    required LoopDivision? division,
    required Set<Declaration> onThreads,
    required bool returnsErrors,
  }) => (body) {
    final lir = body.lower(
      literal: _literal,
      symbol: symbol,
      callbackThread: thread,
      bindings: bindings,
      needsClassTags: needsClassTags,
      everyAllocation: everyAllocation,
      heapCalls: heapCalls,
      inputs: inputs,
      entry: entered[body.declaration],
      returnsErrors: returnsErrors,
    );
    final wide = simplifies
        ? widenLoops(
            lir,
            orders: _laneOrders,
            division: onThreads.contains(body.declaration) ? null : division,
          )
        : lir;
    return exports?.order(wide) ?? wide;
  };

  Future<(_CompiledCode, _Arguments, bool)> _compile(
    Iterable<Declaration> roots,
    Map<Declaration, MirFunction> prepared, {
    Map<BindingWord, int> bindings = const {},
    bool usesHeap = false,
    InitialGrant? grant,
    bool persistent = false,
    _Arguments mode = .unused,
    bool everyAllocation = false,
    bool transfers = false,
    bool watches = false,
    bool hostLinked = false,
    Map<Declaration, CEntry> entered = const {},
    _ExportPlan? exports,
    CallbackThread thread = .darwin,
    IsolateLayout? isolates,
  }) async {
    final needsClassTags = !simplifies || prepared.values.any(_readsTags);
    final heapCalls = usesHeap ? _heapCalls(prepared) : noHeapCalls;
    final (scheduled, helpers, onThreads) = _parallelize(
      prepared,
      roots,
      transfers: transfers,
      persistent: persistent,
      hasIsolates: isolates != null,
    );
    if (!identical(scheduled, prepared)) prepared.clear();
    if (simplifies) _settleLoops(scheduled);
    final (functions, inputs, entry, arities) = _outputs(
      scheduled,
      roots,
      persistent ? heapCalls : noHeapCalls,
      command: persistent,
      analyze: !everyAllocation,
      batch: !usesHeap && helpers.isEmpty,
      mode: mode,
      watches: watches,
    );
    final legal = _entryArities(arities, entered);
    final libraries = helpers.isEmpty
        ? <String>{}
        : _workerImports(transfers, persistent);
    final symbol = _resolver(libraries, exports, transfers: transfers);

    // A native caller can interrupt the register chain at any depth. Use
    // the same slot convention throughout a reentrant image.
    final suspends = heapCalls.collecting.contains(suspendNative);
    final emit = _emitter(legal, grant, symbol, hostLinked, suspends, isolates);
    _placeTables(functions, symbol);
    final division = usesHeap && inputs?.frameOnly != true ? _division : null;
    final lower = _lowering(
      symbol: symbol,
      heapCalls: heapCalls,
      inputs: inputs,
      thread: thread,
      bindings: bindings,
      needsClassTags: needsClassTags,
      everyAllocation: everyAllocation,
      entered: entered,
      exports: exports,
      division: division,
      onThreads: onThreads,
      returnsErrors: entry != null,
    );
    final fragments = <Fragment>[if (entry != null) ...emit(entry)];
    await _drain(functions).map(lower).map(emit).forEach(fragments.addAll);
    if (division?.parts case final parts? when parts.isNotEmpty) {
      fragments.addAll([...parts, tripService()].expand(emit));
      if (helpers.isEmpty) {
        fragments.addAll(_loopThreads(libraries, persistent, isolates != null));
      }
    }
    if (suspends) fragments.addAll(emit(nativeExit()));
    return (
      (fragments: fragments..addAll(helpers), imports: libraries),
      entry == null ? mode : _Arguments.direct,
      inputs?.frameOnly ?? false,
    );
  }

  (
    Map<Declaration, MirFunction>,
    LoweringPlan?,
    LirFunction?,
    Map<Declaration, int>?,
  )
  _outputs(
    Map<Declaration, MirFunction> bodies,
    Iterable<Declaration> roots,
    HeapCalls closed, {
    required bool command,
    required bool analyze,
    required bool batch,
    required _Arguments mode,
    required bool watches,
  }) {
    if (!simplifies) return (bodies, null, null, _signatures);
    if (command) {
      if (analyze) {
        forwardVoidExits(
          bodies,
          returnsNull: {consoleLine, decimalLine, ...endings},
          terminates: commandError,
          exitsProcess: !batch && mode != .direct,
        );
      }
      if (_signatures != null) _verifyPrepared(bodies.values);
    }
    final inputs = analyze
        ? CallInputs(
            bodies,
            roots,
            closed: closed,
            frameBytes: command ? _frameStorage : 0,
          )
        : null;
    final run = command && inputs != null && batch
        ? _lineCommand(inputs, host: _host, mode: mode, watches: watches)
        : null;
    final plan = inputs?.finish();
    final base = plan?.arities(_signatures) ?? _signatures;
    if (run == null) return (bodies, plan, null, base);
    bodies.clear();
    _verifyPrepared(run.producers.values);
    final arities = base == null ? null : {...base, ...run.arities};
    return (run.producers, plan, run.entry, arities);
  }

  /// Optimizes each function after those it calls, so that an inlined body
  /// is the one that would run. A body that suspends is split as soon as
  /// nothing changes it any more, so its callers see what a call of it keeps.
  /// Keep declaration order when inlining removes unreachable callees.
  void _prepare(
    Iterable<Declaration> roots,
    Map<Declaration, MirFunction> bodies, {
    Set<Declaration> returningEntries = const {},
    Features? features,
  }) {
    final suspensions = Suspensions(bodies.values, edges);
    MirFunction split(MirFunction body) {
      final next = suspensions.split(body);
      _signatures?[next.declaration] = next.parameters.length;
      return next;
    }

    if (simplifies) {
      final inliner = LeafInliner(
        bodies,
        returningEntries: returningEntries,
        roots: {
          ...roots,
          // The writer of a line can write a number without its text.
          integerString,
          // Code that moved to another part would be loaded with that.
          if (features != null)
            for (final MapEntry(key: id, value: body) in bodies.entries)
              for (final callee in body.callees)
                if (features[callee] case final home?
                    when !identical(home, features[id]))
                  callee,
        },
        plansThreads: parallel.maximum != 0,
        home: features == null ? null : (id) => features[id],
      );
      for (final id in _calleesFirst(bodies, roots)) {
        final body = suspensions.expand(bodies[id]!);
        var next = inliner.inline(body, maxValues: _maxInlined);
        final inlined = <Declaration>{};
        MirFunction whole;
        do {
          if (!identical(next, body)) {
            _verifyMir(next, .libraryOptimization, closed: true);
          }
          whole = _optimized(next);
          next = inliner.inlineAgain(whole, inlined, maxValues: _maxInlined);
        } while (!identical(next, whole));
        final rest = suspensions.expand(split(whole));
        // A way into the middle of a loop leaves it nothing to be found by.
        final changed = !identical(rest, whole);
        inliner.update(
          changed && rest.dominators.isReducible ? _optimized(rest) : rest,
        );
      }
    } else {
      bodies.updateAll((_, body) => split(body));
    }
    // A cycle can lead from a body to what makes a call of it.
    bodies.updateAll((_, body) => suspensions.expand(body));
    void prune() {
      final live = _references(bodies, roots);
      bodies.removeWhere((id, _) => !live.contains(id));
    }

    prune();
    if (!simplifies) return;
    final folded = LeafInliner(bodies)
        .inlineDifferences(maxValues: _maxInlined);
    if (folded.isEmpty) return;
    _verifyPrepared(folded.values);
    bodies.addAll(folded);
    prune();
  }

  MirFunction _dissolved(MirFunction body) =>
      dissolveObjects(body, maxValues: _maxInlined);

  MirFunction _optimized(MirFunction body) {
    MirFunction optimized;
    var next = _dissolved(readConstantFields(body, _constantField));
    // That a variable always names one object can show only after that. Each
    // further round takes an object away.
    do {
      optimized = next.optimize(
        addShift: target.architecture == .arm64 ? 63 : 3,
      );
      next = _dissolved(optimized);
    } while (!identical(next, optimized));
    if (!identical(body, optimized)) {
      _verifyMir(optimized, .functionOptimization, closed: true);
    }
    return optimized;
  }

  ConstantField? _constantField(String symbol, int field) {
    final data = constants[symbol];
    // Code for objects of other classes reads fields that this one has not.
    if (data == null || data.text != null || field >= data.fields.length) {
      return null;
    }
    final (:bits, :reference) = data.fields[field];
    return (
      bits: bits,
      reference: reference,
      text: reference == null ? null : constants[reference]?.text,
    );
  }
}

/// The functions that [roots] reach. Each follows its callees, except on a
/// cycle.
List<Declaration> _calleesFirst(
  Map<Declaration, MirFunction> bodies,
  Iterable<Declaration> roots,
) {
  final order = <Declaration>[], seen = <Declaration>{};
  Iterator<Declaration> callees(Declaration id) =>
      bodies[id]!.callees.where(bodies.containsKey).iterator;
  for (final root in roots) {
    if (!seen.add(root)) continue;
    final path = [(root, callees(root))];
    while (path.isNotEmpty) {
      final (id, rest) = path.last;
      if (!rest.moveNext()) {
        order.add(id);
        path.removeLast();
      } else if (seen.add(rest.current)) {
        path.add((rest.current, callees(rest.current)));
      }
    }
  }
  return order;
}

/// Cross-function analysis is complete. Keep the emission order, releasing
/// each body before the next one enters lowering.
Stream<MirFunction> _drain(Map<Declaration, MirFunction> bodies) async* {
  for (final id in bodies.keys.toList(growable: false)) {
    yield bodies.remove(id)!;
  }
}

/// Inlining can leave the caller as the only reachable user of a tag.
bool _readsTags(MirFunction body) => body.blocks.any(
  (b) => b.definitions.any(
    (d) => d.$2 is ClassTag || d.$2 is ValueTag || d.$2 is JoinStrings,
  ),
);
