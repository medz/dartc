part of '../dartc_driver.dart';

// Objects and text that die with a call can use this much of its frame.
const _frameStorage = 4096;

/// Only scalar metadata and MIR survive into code generation. In particular
/// this state never holds a declaration or a type of the source.
final class _Codegen(
  final Target target,

  /// The most threads that share independent work, or null without a limit.
  final int? threads, {
  required final bool simplifies,
}) {
  final symbols = <Declaration, String>{
    uncaughtObject: _serviceSymbol(uncaughtObject),
  };

  /// The libraries of the program, which come with the code of the runtime.
  late StandardLibraries libraries;

  /// The file that was asked to be compiled.
  late String source;

  /// Whether the result may need the C library of Linux.
  var usesCLibrary = true;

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
  var tracesErrors = false;

  /// The directory that the paths in a file with the lines of calls count from,
  /// or null without such a file.
  String? linesRoot;
  late Set<Declaration> _scalars;

  /// The functions that threads without an isolate can run.
  Set<Declaration> _heapless = const {};

  /// Those of them that only such threads run, or that cannot fail.
  Set<Declaration> _ofThreads = const {};

  /// Those of them that `@heapless` marks.
  Set<Declaration> _marked = const {};

  /// The functions that C enters, each by types of its own.
  late Iterable<Declaration> _entered;

  /// The function or constant at each place of the tables that code reads, by
  /// symbol.
  final _tables = <String, Map<int, String>>{};
  late final Map<Declaration, int>? _signatures;
  late final _Assets _assets = _Assets(_signatures);

  /// The code of C that becomes part of the program.
  _ForeignCode? _foreignCode;

  this {
    // Every compilation with asserts on checks its SSA, as tests do.
    var verifies = false;
    assert(verifies = true);
    _signatures = verifies
        ? {
            ...libraryServices,
            _waitToPublish: 1,
            ...threadImports(_host),
            throwObject: 1,
            threadValue: 1,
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
  void _take(ProgramFacts front) {
    general = front.generalTags;
    constants = .of(front.constants);
    labels = front.labels;
    tracesErrors = front.tracesErrors;
    edges = front.layouts;
    servesHandles = front.servesHandles;
    _scalars = front.scalarFunctions;
    initial = front.initial;
    _entered = front.entries.keys;
  }

  /// The bodies that are split so far. A call of one can still name it whole.
  Suspensions? _split;

  void _verifyMir(
    MirFunction body,
    SsaPhase phase, {
    bool structured = false,
    bool closed = false,
  }) {
    if (_signatures case final signatures?) {
      verifyMir(
        _split?.expand(body) ?? body,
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
    final table = TableOp.of(body);
    if (table == null) return false;
    _placeTable(id, table, symbol);
    return true;
  });

  /// Takes out the names of all but the first symbols and [texts].
  void _shorten(int names, int texts) {
    symbols.keys.skip(names).toList().forEach(symbols.remove);
    _literals.keys.skip(texts).toList().forEach(_literals.remove);
  }

  void _placeTable(
    Declaration id,
    TableOp<Object> table,
    String Function(Declaration) symbol,
  ) {
    final names = switch (table) {
      FunctionTable(:final targets) => targets.map(symbol),
      ConstantTable(:final targets) => targets,
    };
    _tables[symbol(id)] = Map.fromIterables(table.places, names);
  }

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

  /// Settles the loops of [bodies], or if [late] only of those that make a
  /// chain, and leaves the others to what makes the code. The program tells
  /// the length of a chain by the name that it has in the settled body.
  void _settleLoops(
    Map<Declaration, MirFunction> bodies, {
    required bool late,
  }) {
    bodies.updateAll(
      (_, body) => late && !body.has(.chain) ? body : body.settleLoops(),
    );
    _verifyPrepared(bodies.values);
  }

  Future<(_CompiledCode, _Arguments, bool)> _compile(
    Iterable<Declaration> roots,
    Map<Declaration, MirFunction> prepared, {
    Map<BindingWord, int> bindings = const {},
    bool usesHeap = false,
    InitialGrant? grant,
    bool persistent = false,
    _Arguments mode = .unused,
    bool everyAllocation = false,
    bool watches = false,
    bool hostLinked = false,
    Map<Declaration, CEntry> entered = const {},
    _ExportPlan? exports,
    CallbackThread thread = .darwin,
    int? threadWord,
    IsolateLayout? isolates,
  }) async {
    final needsClassTags = !simplifies || prepared.values.any(_readsTags);
    final heapCalls = usesHeap ? _heapCalls(prepared) : null;
    final (scheduled, helpers, onThreads, transfers) = _parallelize(
      prepared,
      roots,
      persistent: persistent,
      hasIsolates: isolates != null,
    );
    if (!identical(scheduled, prepared)) prepared.clear();
    if (simplifies) _settleLoops(scheduled, late: usesHeap);
    final (functions, inputs, entry, arities) = _outputs(
      scheduled,
      roots,
      (persistent ? heapCalls : null) ?? noHeapCalls,
      command: persistent,
      analyze: !everyAllocation,
      batch: !usesHeap && helpers.isEmpty,
      mode: mode,
      watches: watches,
    );
    final emission = _Emission(
      _Emitting(
        target: target,
        simplifies: simplifies,
        inputs: inputs,
        thread: thread,
        threadWord: threadWord,
        bindings: bindings,
        needsClassTags: needsClassTags,
        everyAllocation: everyAllocation,
        entered: entered,
        exports: exports,
        returnsErrors: entry != null,
        hostLinked: hostLinked,
        isolated: isolates?.offsets ?? const {},
        arities: _entryArities(arities, entered),
        transfers: transfers,
        divides: _shares && usesHeap && inputs?.frameOnly != true,
        dividesMoves: helpers.isNotEmpty,
        onThreads: onThreads,
        heapless: _heapless,
        ofThreads: _ofThreads,
      ),
      symbols,
      heapCalls,
      grant,
    );
    return (
      await _emitted(
        emission,
        entry,
        functions,
        helpers,
        persistent: persistent,
        hasIsolates: isolates != null,
      ),
      entry == null ? mode : _Arguments.direct,
      inputs?.frameOnly ?? false,
    );
  }

  /// The code of [entry] and [functions], then what the threads run: the parts
  /// of loops and [helpers].
  Future<_CompiledCode> _emitted(
    _Emission emission,
    LirFunction? entry,
    Map<Declaration, MirFunction> functions,
    List<Fragment> helpers, {
    required bool persistent,
    required bool hasIsolates,
  }) async {
    final imports = emission.imports;
    if (helpers.isNotEmpty) {
      imports.addAll(_workerImports(emission.transfers, persistent));
    }
    _placeTables(functions, emission.symbol);
    final fragments = <Fragment>[if (entry != null) ...emission.emit(entry)];
    final (:code, :parts) = await emission.all(functions, _literal);
    fragments.addAll(code);
    if (parts.isNotEmpty) {
      fragments
        ..addAll(parts)
        ..addAll(emission.emit(tripService()));
      if (helpers.isEmpty) {
        fragments.addAll(_loopThreads(imports, persistent, hasIsolates));
      }
    }
    return (fragments: fragments..addAll(helpers), imports: imports);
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
  Future<void> _prepare(
    Iterable<Declaration> roots,
    Map<Declaration, MirFunction> bodies, {
    Set<Declaration> returningEntries = const {},
    Set<Declaration> parts = const {},
    Features? features,
  }) async {
    final suspensions = _split = Suspensions(
      bodies.values,
      edges,
      keepsLines: tracesErrors,
    );
    MirFunction split(MirFunction body) {
      final next = suspensions.split(body);
      _signatures?[next.declaration] = next.parameters.length;
      return next;
    }

    MirFunction? Function(Declaration) bodyOf = (id) => bodies[id];
    var levels = const <List<Declaration>>[];
    LeafInliner? inliner;
    if (simplifies) {
      inliner = LeafInliner(
        bodies,
        returningEntries: returningEntries,
        parts: parts,
        roots: {
          ...roots,
          ..._entered,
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
        scalars: _shares ? _scalars : const {},
        apart: _marked,
        home: features == null && _heapless.isEmpty
            ? null
            : (id) => (features?[id], _heapless.contains(id)),
        tags: general,
        keepsLines: tracesErrors || linesRoot != null,
      );
      levels = await _optimizeAll(roots, bodies, inliner, suspensions, split);
      bodyOf = inliner.bodyOf;
    } else {
      bodies.updateAll((_, body) => split(body));
    }
    final live = <Declaration, MirFunction>{};
    _references((id) {
      final body = bodyOf(id);
      // A cycle can lead from a body to what makes a call of it.
      if (body == null) return null;
      return (live[id] = suspensions.expand(body)).callees;
    }, roots);
    bodies
      ..removeWhere((id, _) => !live.containsKey(id))
      ..updateAll((id, _) => live[id]!);
    if (inliner != null) {
      final data = (
        bodyOf: (Declaration id) => live[id],
        fieldOf: _constantField,
      );
      final asks = isaOf(target).services
          .containsKey(_serviceSymbol(cipherInstructions));
      bodies.updateAll((_, body) => recognizeBits(body, data, asks: asks));
      inliner.trimArguments(levels);
      _signatures?.addAll({
        for (final b in bodies.values) b.declaration: b.parameters.length,
      });
    }
    if (tracesErrors) keepFrames(bodies);
    // Only what is left of the program needs code of C.
    _foreignCode?.select(bodies.values);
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

/// Inlining can leave the caller as the only reachable user of a tag.
bool _readsTags(MirFunction body) =>
    body.has(.classTag) ||
    body.has(.allocation) && _hasOp(body, (op) => op is JoinStrings);
