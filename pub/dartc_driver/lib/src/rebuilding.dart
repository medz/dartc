part of '../dartc_driver.dart';

/// The code of one function, and what has to be known of it to put a program
/// together.
final class _KeptCode({
  /// What it was made of, or null for one that C enters, which also follows
  /// from how C does that.
  required final BuiltFunction? source,

  /// Its class tag if something starts it, and the tags of what it starts.
  required final int? startedAs,
  required final Map<Declaration, int> starts,

  /// The references in its activation, if something starts it.
  required final InstanceEdges? activation,

  /// The functions whose calls can end it, and those of them that leave its
  /// frame in place.
  required final Set<Declaration?> last,
  required final Set<Declaration?> framed,
  required final List<Declaration> callees,
  required final Set<BindingWord> words,
  required final List<HeapShape> shapes,
  required final TableOp<Object>? table,
  required final bool entersC,
}) {
  late final List<Fragment> code;
  late final List<String> imports;
}

/// What holds for all code of a program and is only known once its functions
/// are. Code for anything else is of no use.
typedef _Surroundings = ({
  CallbackThread thread,
  int? threadWord,
  bool callsBack,
  bool isolates,
  _LastingWords words,
});

/// A command that is built again each time that its source changes. It keeps the
/// code of each function and only makes that of those that are others now.
///
/// So the code of a function follows from nothing that only the whole program
/// tells: each call can throw and can collect, and each object is on the heap.
/// A program that is to last comes from an [ObjectPlan] alone.
final _clock = Stopwatch()..start();

/// Tells how long the part that ends took.
void _mark(String part) {
  if (Platform.environment['DARTC_PARTS'] == null) return;
  stderr.writeln('${_clock.elapsedMilliseconds} ms  $part');
  _clock.reset();
}

final class CommandBuilder(final ObjectPlan Function() _newPlan) {
  late ObjectPlan _plan;
  late Numbering _numbering;
  var _kept = <Declaration, _KeptCode>{};
  _Surroundings? _surroundings;

  /// What else the code that is kept was made for.
  Object? _circumstances;
  var _heapless = const <Declaration>{};

  /// Whether the last program needed an [ObjectPlan].
  var _isWhole = false;
  _Arguments _arguments = .unused;
  _LinkedBase? _base;

  this {
    _start();
  }

  _Codegen get _code => _plan._code;

  void _start() {
    _plan = _newPlan();
    _numbering = Numbering(keepsLines: _plan.tracesErrors);
    _kept = {};
    _surroundings = null;
    _base = null;
  }

  /// Makes [program] as it is now. Little of what this needs for that is used
  /// again, and what it reads of the program is not.
  Future<EmitCommand> read(
    Program program, {
    required String identifier,
    required bool namesFunctions,
    AssetDemands? assets,
  }) async {
    Future<EmitCommand> whole() async {
      final plan = _newPlan();
      await plan.readCommand(program, assets: assets);
      _isWhole = _needsWhole(plan._front);
      return plan.command(
        identifier: identifier,
        namesFunctions: namesFunctions,
        assets: assets,
      );
    }

    // What is left of the program decides what it needs of libraries of C.
    if (_isWhole || (assets?.linked.isNotEmpty ?? false)) return await whole();
    if (_numbering.isWorn) _start();
    _mark('read, check, run');
    try {
      await _plan.readCommand(program, numbering: _numbering);
    } on Refusal {
      // The numbering stopped in between.
      _start();
      rethrow;
    }
    _mark('translate');
    final read = _plan._read!;
    _plan._read = null;
    if (_needsWhole(read.facts)) {
      _start();
      return await whole();
    }
    return () => _build(
      read,
      identifier: identifier,
      namesFunctions: namesFunctions,
      demands: assets,
    );
  }

  /// Whether only the whole program tells how its functions become code: where
  /// it is in several files, or threads run functions without the heap.
  static bool _needsWhole(ProgramFacts facts) =>
      facts.features != null ||
      facts.entries.values.any((e) => e.heapless == .onThread);

  Future<CommandImage> _build(
    MirProgram read, {
    required String identifier,
    required bool namesFunctions,
    required AssetDemands? demands,
  }) async {
    final facts = read.facts, root = facts.start!;
    _code._take(facts);
    final functions = {for (final f in read.functions) f.code.declaration: f};
    final circumstances = (
      facts.readsTraces,
      facts.servesHandles,
      functions.containsKey(endInterrupted),
    );
    _mark('before');
    final heapless = _heaplessOf(read, functions);
    if (circumstances != _circumstances || !_isSame(heapless, _heapless)) {
      _kept = {};
    }
    _circumstances = circumstances;
    _heapless = heapless;
    late _Changed changed;
    late _Surroundings surroundings;
    while (true) {
      changed = _Changed(_plan, read, functions, _kept, heapless)..find();
      surroundings = _around(facts, functions, changed);
      if (_kept.isEmpty || surroundings == _surroundings) break;
      // Everything was made for others.
      _kept = {};
    }
    _mark('changed: ${changed.bodies.length}');
    _surroundings = surroundings;
    final reached = changed.reachedFrom(root);
    if (changed.bodies[root] case final body?) _arguments = _argumentsOf(body);
    final bindings = surroundings.words.bindings(facts.initial);
    final isolates = surroundings.isolates
        ? _code._isolateLayout(bindings, surroundings.thread)
        : null;
    final emission = _emissionOf(surroundings, functions, bindings, isolates);
    await _emit(emission, changed);
    _mark('emit');
    _kept = {
      for (final id in functions.keys)
        if (reached.contains(id)) id: (changed.made[id] ?? _kept[id])!,
    };
    final live = _kept.values;
    _placeTables(emission);
    if (_base case final base?) {
      try {
        final bytes = base.patched(
          [
            for (final MapEntry(:key, :value) in _kept.entries)
              if (!identical(value, base._kept[key])) key,
          ],
          _kept,
          _code,
          facts.layouts,
          bindings,
          _arguments,
          surroundings,
        );
        _mark('patched');
        return .ofBytes(bytes);
      } on _NeedsLink catch (error) {
        _mark('LINK ${error.why}');
      }
    }
    final _CompiledCode code = (
      fragments: [for (final f in live) ...f.code],
      imports: {...emission.imports, for (final f in live) ...f.imports},
    );
    _mark('gather ${live.length}');
    if (Platform.environment['DARTC_PARTS'] != null) _tellSizes(read);
    keepsPlaces = true;
    final image = await _code._image(
      root,
      code,
      heap: _layouts(live, facts.layouts),
      usesHeap: true,
      mode: _arguments,
      arguments: _arguments,
      bindings: bindings,
      isolates: isolates,
      thread: surroundings.thread,
      hasThreadWord: surroundings.threadWord != null,
      watches: true,
      lineBytes: _code._lineBytes(const []),
      demands: demands,
      identifier: identifier,
      namesFunctions: namesFunctions,
      collectsAlways: _plan.collectsAlways,
      quickly: true,
    );
    _mark('link and write');
    _base = switch (lastPlaces) {
      final places? => _LinkedBase(
        image.bytes,
        places,
        _kept,
        _layouts(live, facts.layouts),
        (
          literals: {..._code._literals},
          constants: {..._code.constants},
          tables: {..._code._tables},
        ),
        _arguments,
        surroundings,
        bindings._words,
      ),
      _ => null,
    };
    lastPlaces = null;
    keepsPlaces = false;
    _mark('base');
    return image;
  }

  void _placeTables(_Emission emission) {
    _code._tables.clear();
    _kept.forEach((id, kept) {
      if (kept.table case final table?) {
        _code._placeTable(id, table, emission.symbol);
      }
    });
  }

  void _tellSizes(MirProgram read) {
    final sizes = <String, List<int>>{},
        own = {for (final r in _kept.keys) r.library};
    final kinds = <String, String>{}, kindOf = <String, String>{};
    final root = Platform.environment['DARTC_OWN'] ?? 'package:dartdoc/';
    for (final id in own) {
      kindOf[id] = id.startsWith('dartc:') && !id.startsWith('dartc:_')
          ? 'late'
          : id.startsWith('dart')
          ? 'sdk'
          : id.startsWith(root) || id.startsWith('file:')
          ? 'own'
          : 'dep';
    }
    _kept.forEach((id, k) {
      final kind = kindOf[id.library]!;
      for (final f in k.code) {
        kinds[f.symbol] = kind;
      }
    });
    _kept.forEach((id, k) {
      final s = sizes[kindOf[id.library]!] ??= List.filled(12, 0);
      s[0]++;
      if (k.table != null) s[1]++;
      s[2] += k.source?.code.size ?? 0;
      for (final f in k.code) {
        s[3] += f.code.length;
        s[4] += f.relocations.length;
        s[5] += f.safepoints.length;
        for (final r in f.relocations) {
          final to = kinds[r.symbol];
          s[switch (to) {
            'own' => 6,
            'dep' => 7,
            'sdk' => 8,
            'late' => 9,
            _ => 10,
          }]++;
        }
      }
    });
    stderr.writeln(
      'SIZES kind functions tables mir code relocations safepoints '
      'to own, dep, sdk, late, other',
    );
    sizes.forEach((k, v) => stderr.writeln('SIZES $k ${v.join(' ')}'));
    stderr.writeln('SIZES rss ${ProcessInfo.currentRss >> 20}');
    collectNext();
  }

  /// The [functions] that do without the heap.
  Set<Declaration> _heaplessOf(
    MirProgram read,
    Map<Declaration, BuiltFunction> functions,
  ) {
    final facts = read.facts, bodies = <Declaration, MirFunction>{};
    final pending = [
      ...facts.heapless.keys,
      for (final MapEntry(key: id, :value) in facts.entries.entries)
        if (value.heapless != null) id,
    ];
    while (pending.isNotEmpty) {
      final id = pending.removeLast(), function = functions[id];
      if (function == null || bodies.containsKey(id)) continue;
      final body = function.code.open(read.operations);
      pending.addAll((bodies[id] = _pruneIntegerBranches(body)).callees);
    }
    return _heaplessFunctions(bodies, facts).all;
  }

  /// Gives back the memory that only the last build needed.
  void rest() => collectNext();

  /// What holds for the program once it has what [changed].
  _Surroundings _around(
    ProgramFacts facts,
    Map<Declaration, BuiltFunction> functions,
    _Changed changed,
  ) {
    final words = <BindingWord>{};
    var entersC = false, setsThread = false, checksThread = false;
    for (final id in functions.keys) {
      final own = (changed.made[id] ?? _kept[id])!;
      words.addAll(own.words);
      entersC |= own.entersC;
      if (own.callees.isEmpty) continue;
      setsThread |= own.callees.contains(setThreadValue);
      checksThread |= own.callees.contains(checkCallbackThread);
    }
    final places = _surroundings?.words;
    return (
      thread: _code._callbackThreadOf(entersC: entersC),
      threadWord: _code._threadWordOf(setsThread: setsThread),
      callsBack: facts.servesHandles || checksThread,
      isolates: facts.startsIsolates,
      words: places != null && places.take(words) ? places : .around(words),
    );
  }

  _Emission _emissionOf(
    _Surroundings surroundings,
    Map<Declaration, BuiltFunction> functions,
    _Bindings bindings,
    IsolateLayout? isolates,
  ) {
    final entered = _plan._callbackEntries();
    return _Emission(
      _Emitting(
        target: _code.target,
        simplifies: false,
        inputs: null,
        thread: surroundings.thread,
        threadWord: surroundings.threadWord,
        bindings: bindings.offsets,
        needsClassTags: true,
        everyAllocation: _plan.collectsAlways,
        entered: entered,
        exports: null,
        returnsErrors: false,
        hostLinked: false,
        isolated: isolates?.offsets ?? const {},
        arities: _code._entryArities(_code._signatures, entered),
        transfers: false,
        divides: false,
        dividesMoves: false,
        onThreads: const {},
        heapless: _heapless,
        ofThreads: const {},
        keepsEach: true,
      ),
      _code.symbols,
      (collecting: {...functions.keys}, retainingNothing: const {}),
      null,
    );
  }

  /// Makes the code of what [changed].
  Future<void> _emit(_Emission emission, _Changed changed) async {
    final _Changed(:bodies, :made) = changed;
    if (_surroundings!.callsBack) _code._nativeExits(bodies);
    bodies.removeWhere((id, _) {
      final own = made[id]!;
      if (own.table == null) return false;
      own
        ..code = const []
        ..imports = const [];
      return true;
    });
    final ids = bodies.keys.toList(), waiting = bodies.values.toList();
    bodies.clear();
    for (final function in await emission._finished(waiting)) {
      final names = {
        for (final (i, text) in function.texts.indexed)
          _Emission._textName(i): _code._literal(text),
      };
      made[ids[function.place]]!
        ..code = [for (final f in function.code) f.renamed(names)]
        ..imports = function.imports;
    }
  }

  static Map<int, HeapLayout> _layouts(
    Iterable<_KeptCode> functions,
    Map<int, InstanceEdges> classes,
  ) {
    final edges = {
      ...classes,
      for (final _KeptCode(:startedAs, :activation) in functions)
        ?startedAs: ?activation,
    };
    return {
      for (final function in functions)
        for (final shape in function.shapes) shape.tag: _layoutOf(shape, edges),
    };
  }
}

bool _isSame(Set<Declaration?> a, Set<Declaration?> b) =>
    a.length == b.length && a.every(b.contains);

/// The functions of a program that are not as they were when the code in [_kept]
/// was made, or that follow from such a one.
final class _Changed(
  final ObjectPlan _plan,
  final MirProgram _read,
  final Map<Declaration, BuiltFunction> _functions,
  final Map<Declaration, _KeptCode> _kept,
  final Set<Declaration> _heapless,
) {
  /// Each of them, ready to become code.
  final bodies = <Declaration, MirFunction>{};
  final made = <Declaration, _KeptCode>{};

  /// The functions as the front end gives them, and what each starts.
  final _opened = <Declaration, MirFunction>{};
  final _starts = <Declaration, Map<Declaration, int>>{};

  void find() {
    final entries = _read.facts.entries;
    _functions.forEach((id, function) {
      if (entries.containsKey(id) || !identical(_kept[id]?.source, function)) {
        _open(id);
      }
    });
    final started = <Declaration, int>{};
    for (final id in _functions.keys) {
      started.addAll(_starts[id] ?? _kept[id]!.starts);
    }
    final others = {
      for (final id in _opened.keys)
        if (started.containsKey(id)) id,
    };
    for (final MapEntry(key: id, value: own) in _kept.entries) {
      if (_opened.containsKey(id) || !_functions.containsKey(id)) continue;
      // Who starts one makes its activation.
      if (own.startedAs != started[id] ||
          own.starts.keys.any(others.contains)) {
        _open(id);
      }
    }
    _finish(started, _opened.keys.toList());
    if (_plan.tracesErrors) _keepFrames(started);
  }

  /// What the program runs from [root] on. Nothing else becomes code, which
  /// could then refer to what has none yet.
  Set<Declaration> reachedFrom(Declaration root) {
    final reached = _references((id) => (made[id] ?? _kept[id])?.callees, [
      root,
    ]);
    for (final id in reached) {
      if (_plan._isMissing(id, _functions)) {
        if (Platform.environment['DARTC_PARTS'] != null) {
          stderr.writeln(
            'MISSING $id from ${[for (final k in reached)
              if ((made[k] ?? _kept[k])?.callees.contains(id) ?? false) k]}',
          );
        }
        throw _read.facts.refusals[id]!;
      }
    }
    bodies.removeWhere((id, _) => !reached.contains(id));
    return reached;
  }

  void _open(Declaration id) {
    final body = _opened[id] = _bodyOf(id);
    _starts[id] = {
      for (final block in body.blocks)
        for (final (_, op) in block.definitions)
          if (op case Activate(:final target, :final classTag))
            target: classTag,
    };
  }

  MirFunction _bodyOf(Declaration id) {
    final facts = _read.facts;
    final body = placeOnHeap(
      settleThrowsApart(
        _pruneIntegerBranches(_functions[id]!.code.open(_read.operations)),
        facts.failures,
        hasBody: _functions.containsKey,
        readsTraces: facts.readsTraces,
      ),
    );
    if (!facts.startsIsolates || !_functions.containsKey(endInterrupted)) {
      return body;
    }
    final own = {id: body};
    _pollInterrupts(own, _heapless, each: true);
    return own[id]!;
  }

  /// Makes [bodies] of the functions [ids] that are open.
  void _finish(Map<Declaration, int> started, List<Declaration> ids) {
    final code = _plan._code, edges = <int, InstanceEdges>{};
    final suspensions = Suspensions(
      const [],
      edges,
      keepsLines: _plan.tracesErrors,
      started: started,
    );
    final parts = <Declaration, MirFunction>{};
    void split(Declaration id) {
      if (started.containsKey(id) && _functions.containsKey(id)) {
        parts[id] ??= suspensions.split(_opened[id] ?? _bodyOf(id));
      }
    }

    for (final id in ids) {
      split(id);
      _starts[id]!.keys.forEach(split);
    }
    for (final id in ids) {
      final body = suspensions.expand(parts[id] ?? _opened[id]!);
      bodies[id] = body;
      _plan._nameBody(id);
      code._signatures?[id] = body.parameters.length;
      made[id] = _KeptCode(
        source: _read.facts.entries.containsKey(id) ? null : _functions[id],
        startedAs: started[id],
        starts: _starts[id]!,
        activation: edges[started[id]],
        last: _plan.tracesErrors ? lastCallees(body) : const {},
        framed: {},
        callees: body.callees,
        words: {...body.bindingWords},
        shapes: [
          for (final block in body.blocks)
            for (final (_, op) in block.definitions) ...op.effects.allocates,
        ],
        table: TableOp.of(body),
        entersC: code._entersC(body),
      );
    }
  }

  /// Has calls that end a function keep its frame where that is right now, which
  /// can be another answer for a function that is the same.
  void _keepFrames(Map<Declaration, int> started) {
    _KeptCode codeOf(Declaration id) => (made[id] ?? _kept[id])!;
    final circles = circlesOf({
      for (final id in _functions.keys) id: codeOf(id).last,
    });
    Set<Declaration?> framed(Declaration id) => {
      for (final callee in codeOf(id).last)
        if (circles[callee] != circles[id]) callee,
    };
    final more = [
      for (final id in _functions.keys)
        if (!made.containsKey(id) && !_isSame(framed(id), _kept[id]!.framed))
          id,
    ];
    more.forEach(_open);
    _finish(started, more);
    bodies.updateAll((id, body) {
      made[id]!.framed.addAll(framed(id));
      return keepFrame(body, circles);
    });
  }
}

/// The places of the words of all variables, which keep them while the program
/// changes. The traced ones come first, and both have room for more.
final class _LastingWords(final int _traced, final int _others) {
  final _places = <BindingWord, int>{};
  late final _freeTraced = [for (var i = _traced - 1; i >= 0; i--) i];
  late final _freeOthers = [for (var i = _others - 1; i >= 0; i--) _traced + i];

  List<int> _freeFor(BindingWord word) =>
      word.traced ? _freeTraced : _freeOthers;

  /// The places of [words].
  static _LastingWords around(Set<BindingWord> words) {
    int room(int count) => count + count ~/ 2 + 256;
    final traced = words.where((w) => w.traced).length;
    return _LastingWords(room(traced), room(words.length - traced))
      ..take(words);
  }

  /// Gives each of [words] a place, and takes those of others. False if there is
  /// not enough room.
  bool take(Set<BindingWord> words) {
    _places.removeWhere((word, place) {
      if (words.contains(word)) return false;
      _freeFor(word).add(place);
      return true;
    });
    for (final word in words) {
      if (_places.containsKey(word)) continue;
      final free = _freeFor(word);
      if (free.isEmpty) return false;
      _places[word] = free.removeLast();
    }
    return true;
  }

  _Bindings bindings(
    Map<Declaration, List<({int bits, String? reference})>> initial,
  ) {
    final words = List<({int bits, String? reference})>.filled(
      _traced + _others,
      (bits: 0, reference: null),
    );
    _places.forEach((word, place) {
      if (initial[word.getter]?[word.lane] case final given?) {
        words[place] = given;
      }
    });
    return _Bindings(
      _places.map((word, place) => MapEntry(word, 8 * place)),
      words,
      traced: _traced,
    );
  }
}
