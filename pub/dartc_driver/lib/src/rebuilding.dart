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

/// What the last program told of all its functions. It holds for the next one too
/// unless what it follows from is not the same there.
final class _LastTime() {
  /// The class tags of what something starts.
  Map<Declaration, int>? started;

  /// The circles of calls that end functions.
  Map<Declaration?, int>? circles;
}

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
  var _last = _LastTime();

  /// How many functions are translated for a program before the next ones start
  /// from that one.
  int get _most => 1000 + _kept.length ~/ 10;

  /// Keeps no code.
  void _forget() {
    _kept = {};
    _last = _LastTime();
    _base = null;
  }

  this {
    _start();
  }

  _Codegen get _code => _plan._code;
  bool get _collectsAlways =>
      _plan.collectsAlways || Platform.environment['DARTC_ALWAYS'] != null;

  void _start() {
    _plan = _newPlan();
    _numbering = Numbering(keepsLines: _plan.tracesErrors);
    _forget();
    _surroundings = null;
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
    if (_base case final base?) _goBack(base);
    try {
      await _plan.readCommand(program, numbering: _numbering);
    } on Refusal {
      // The numbering stopped in between.
      if (_base == null) _start();
      rethrow;
    }
    _mark('translate');
    if (_numbering.isOther ||
        _numbering.isWhole || _numbering.translated > _most) {
      // The next ones would have to do as much again.
      _base = null;
    }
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

  /// Has all be as it was when [base] was made.
  void _goBack(_LinkedBase base) {
    _numbering.reset();
    base.leave(_kept);
    _arguments = base.arguments;
    _surroundings = base.surroundings;
    _last
      ..started = base._started
      ..circles = base._circles;
    _code._shorten(base._symbolCount, base._textCount);
  }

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
      _forget();
    }
    _circumstances = circumstances;
    _heapless = heapless;
    late _Changed changed;
    late _Surroundings surroundings;
    while (true) {
      changed = _Changed(_plan, read, functions, _kept, heapless, _last)
        ..find();
      _mark('  frames');
      surroundings = _around(facts, functions, changed);
      _mark('  around');
      if (_kept.isEmpty || surroundings == _surroundings) break;
      // Everything was made for others.
      _forget();
    }
    _mark('changed: ${changed.bodies.length}');
    _surroundings = surroundings;
    final made = changed.reached(root);
    _mark('reached');
    if (changed.bodies[root] case final body?) _arguments = _argumentsOf(body);
    final bindings = surroundings.words.bindings(facts.initial);
    final isolates = surroundings.isolates
        ? _code._isolateLayout(bindings, surroundings.thread)
        : null;
    final emission = _emissionOf(surroundings, functions, bindings, isolates);
    await _emit(emission, changed);
    _mark('emit');
    final base = _base;
    for (final id in made) {
      base?.before(id, _kept[id]);
      _kept[id] = changed.made[id]!;
    }
    _mark('kept');
    if (base != null) {
      try {
        final bytes = base.patched(
          _kept,
          _code,
          _numbering.reserved,
          emission.symbol,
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
    final reached = _references((id) => _kept[id]?.callees, [root]);
    _kept = {
      for (final id in functions.keys)
        if (reached.contains(id)) id: _kept[id]!,
    };
    final live = _kept.values;
    _placeTables(emission);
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
      collectsAlways: _collectsAlways,
      quickly: true,
    );
    _mark('link and write');
    _numbering.mark();
    _base = switch (lastPlaces) {
      final places? => _LinkedBase(
        image.bytes,
        places,
        _layouts(live, facts.layouts),
        (
          literals: {..._code._literals},
          constants: {..._code.constants},
          tables: {..._code._tables},
        ),
        _arguments,
        surroundings,
        bindings._words,
        _last.started!,
        _last.circles,
        _code.symbols.length,
        _code._literals.length,
        surroundings.words.places,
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
    final last = _surroundings;
    if (_base != null &&
        last != null &&
        last.isolates == facts.startsIsolates &&
        (last.callsBack || !facts.servesHandles) &&
        changed.made.values.every(
          (own) =>
              last.words.has(own.words) &&
              (!own.entersC || last.thread == .linuxHost) &&
              (last.threadWord != null ||
                  !own.callees.contains(setThreadValue)) &&
              (last.callsBack || !own.callees.contains(checkCallbackThread)),
        )) {
      return last;
    }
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
        everyAllocation: _collectsAlways,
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
  final _LastTime _last,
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
    _mark('  opened ${_opened.length}');
    final started = _startedNow();
    final others = {
      for (final id in _opened.keys)
        if (started.containsKey(id)) id,
    };
    final isSame = identical(started, _last.started);
    _last.started = started;
    if (!isSame || others.isNotEmpty)
      for (final MapEntry(key: id, value: own) in _kept.entries) {
        if (_opened.containsKey(id) || !_functions.containsKey(id)) continue;
        // Who starts one makes its activation.
        if (own.startedAs != started[id] ||
            own.starts.keys.any(others.contains)) {
          _open(id);
        }
      }
    _mark('  started');
    _finish(started, _opened.keys.toList());
    _mark('  finished');
    if (_plan.tracesErrors) _keepFrames(started);
  }

  /// The class tags of all functions that something starts.
  Map<Declaration, int> _startedNow() {
    final last = _last.started;
    if (last != null &&
        _starts.entries.every((entry) {
          final before = _kept[entry.key]?.starts ?? const {};
          return entry.value.length == before.length &&
              entry.value.entries.every((e) => before[e.key] == e.value);
        })) {
      return last;
    }
    final started = <Declaration, int>{};
    for (final id in _functions.keys) {
      started.addAll(_starts[id] ?? _kept[id]?.starts ?? const {});
    }
    return started;
  }

  /// Those that are [made] and that the program runs from [root] on. Nothing
  /// else becomes code, which could then refer to what has none yet. What the
  /// program only ran before counts too.
  List<Declaration> reached(Declaration root) {
    final more = <Declaration>{}, pending = <Declaration>[];
    void visit(Declaration id) {
      if (!_functions.containsKey(id)) {
        if (_plan._isMissing(id, _functions)) _refuse(root, id);
      } else if (!_kept.containsKey(id) && more.add(id)) {
        pending.add(id);
      }
    }

    visit(root);
    for (final MapEntry(key: id, value: own) in made.entries) {
      if (_kept.containsKey(id)) own.callees.forEach(visit);
    }
    while (pending.isNotEmpty) {
      made[pending.removeLast()]!.callees.forEach(visit);
    }
    bodies.removeWhere((id, _) => !_kept.containsKey(id) && !more.contains(id));
    return bodies.keys.toList();
  }

  /// Throws what is wrong with [missing] if the program does run it.
  void _refuse(Declaration root, Declaration missing) {
    final reached = _references((id) => (made[id] ?? _kept[id])?.callees, [
      root,
    ]);
    if (!reached.contains(missing)) return;
    // The code that this made is not kept.
    _last
      ..started = null
      ..circles = null;
    throw _read.facts.refusals[missing]!;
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
    // No circle goes through what does not end in a call itself.
    bool isNoWay(Declaration? id) =>
        id != null && ((made[id] ?? _kept[id])?.last.isEmpty ?? true);
    bool hasSame(Set<Declaration?> a, Set<Declaration?> b) =>
        a.difference(b).every(isNoWay) && b.difference(a).every(isNoWay);
    final last = _last.circles;
    final isSame =
        last != null &&
        made.entries.every(
          (e) => hasSame(e.value.last, _kept[e.key]?.last ?? const {}),
        );
    final circles = _last.circles = isSame
        ? last
        : circlesOf({for (final id in _functions.keys) id: codeOf(id).last});
    Set<Declaration?> framed(Declaration id) => {
      for (final callee in codeOf(id).last)
        if (circles[callee] != circles[id]) callee,
    };
    for (final id in made.keys) {
      circles[id] ??= -1 - circles.length;
    }
    final more = [
      if (!isSame)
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

/// Which word is where, and the places without one, of which the first are for
/// those that the collector looks at.
typedef _WordPlaces = (Map<BindingWord, int>, List<int>, List<int>);

/// The places of the words of all variables, which keep them while the program
/// changes. The traced ones come first, and both have room for more.
final class _LastingWords(final int _traced, final int _others) {
  final _places = <BindingWord, int>{};
  late final _freeTraced = [for (var i = _traced - 1; i >= 0; i--) i];
  late final _freeOthers = [for (var i = _others - 1; i >= 0; i--) _traced + i];

  List<int> _freeFor(BindingWord word) =>
      word.traced ? _freeTraced : _freeOthers;

  _WordPlaces get places => ({..._places}, [..._freeTraced], [..._freeOthers]);

  void goBack(_WordPlaces old) {
    _places
      ..clear()
      ..addAll(old.$1);
    for (final (free, old) in [(_freeTraced, old.$2), (_freeOthers, old.$3)]) {
      free
        ..clear()
        ..addAll(old);
    }
  }

  bool has(Set<BindingWord> words) => words.every(_places.containsKey);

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
