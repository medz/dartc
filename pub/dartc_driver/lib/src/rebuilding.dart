part of '../dartc_driver.dart';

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
final class CommandBuilder(
  final ObjectPlan Function() _newPlan, {

  /// The directory for what one program after the other needs little of.
  var String? _place,
}) {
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

  /// The files of the base, and how many there were.
  _CodeFile? _codeFile;
  var _files = 0;

  /// Whether the last program was linked whole, and those after it start there.
  bool isAnew = false;

  /// Whether what the directory has is still that of the last program that was linked
  /// whole.
  bool get lasts => _codeFile != null;

  /// Tells where the files are now.
  void moveTo(String place) {
    final file = _codeFile;
    if (file != null) {
      file._path = '$place/${Uri.file(file._path).pathSegments.last}';
    }
    _place = place;
  }

  /// How many functions are translated for a program before the next ones start
  /// from that one.
  int get _most => 1000 + _kept.length ~/ 10;

  /// Keeps no code.
  void _forget() {
    _kept = {};
    _last = _LastTime();
    _base = null;
    _codeFile?.delete();
    _codeFile = null;
  }

  this {
    _start();
  }

  _Codegen get _code => _plan._code;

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
    isAnew = false;
    if (_base case final base?) _goBack(base);
    try {
      await _plan.readCommand(program, numbering: _numbering);
    } on Refusal {
      // The numbering stopped in between.
      if (_base == null) _start();
      rethrow;
    }
    if (_numbering.isOther ||
        _numbering.isWhole ||
        _numbering.translated > _most) {
      // The next ones would have to do as much again.
      _base = null;
    }
    final read = _plan._read!;
    _plan._read = null;
    if (_needsWhole(read.facts)) {
      _start();
      return await whole();
    }
    return () async {
      var isDone = false;
      try {
        final image = await _build(
          read,
          identifier: identifier,
          namesFunctions: namesFunctions,
          demands: assets ?? AssetDemands(),
        );
        isDone = true;
        return image;
      } finally {
        // The next program cannot go on from half of one.
        if (!isDone && _base == null) _start();
      }
    };
  }

  /// Whether only the whole program tells how its functions become code: where
  /// it is in several files, or functions fail without the heap.
  static bool _needsWhole(ProgramFacts facts) =>
      facts.features != null ||
      facts.heapless.containsKey(facts.start) ||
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
    required AssetDemands demands,
  }) async {
    final facts = read.facts, root = facts.start!;
    _code._take(facts);
    final functions = {for (final f in read.functions) f.code.declaration: f};
    final circumstances = (
      facts.readsTraces,
      facts.servesHandles,
      functions.containsKey(endInterrupted),
    );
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
      surroundings = _around(facts, functions, changed, demands);
      if (_kept.isEmpty || surroundings == _surroundings) break;
      // Everything was made for others.
      _forget();
    }
    _surroundings = surroundings;
    final made = changed.reached(root);
    if (changed.made.containsKey(root)) {
      _arguments = _argumentsOf(changed._expanded(root));
    }
    final bindings = surroundings.words.bindings(facts.initial);
    final isolates = surroundings.isolates
        ? _code._isolateLayout(bindings, surroundings.thread)
        : null;
    final emission = _emissionOf(surroundings, functions, bindings, isolates);
    await _emit(emission, changed, made);
    final base = _base;
    for (final id in made) {
      base?.before(id, _kept[id]);
      _kept[id] = changed.made[id]!;
    }
    if (base != null && demands.hasSuppliesOf(base._demands)) {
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
        demands.demandAllOf(base._demands);
        return .ofBytes(bytes);
      } on _NeedsLink {
        // All of it is linked below.
      }
    }
    return await _linked(
      read,
      functions,
      emission,
      surroundings,
      bindings,
      isolates,
      demands: demands,
      identifier: identifier,
      namesFunctions: namesFunctions,
    );
  }

  /// Links all of the program, for those after it to start there.
  Future<CommandImage> _linked(
    MirProgram read,
    Map<Declaration, BuiltFunction> functions,
    _Emission emission,
    _Surroundings surroundings,
    _Bindings bindings,
    IsolateLayout? isolates, {
    required AssetDemands demands,
    required String identifier,
    required bool namesFunctions,
  }) async {
    final facts = read.facts, root = facts.start!;
    final reached = _references((id) => _kept[id]?.callees, [root]);
    _kept = {
      for (final id in functions.keys)
        if (reached.contains(id)) id: _kept[id]!,
    };
    final live = _kept.values;
    _placeTables(emission);
    final _CompiledCode code = (
      fragments: switch (_codeFile) {
        null => [for (final f in live) ...f.code],
        final file => file.whole(() => [for (final f in live) ...f.code]),
      },
      imports: {...emission.imports, for (final f in live) ...f.imports},
    );
    LinkedImage? linked;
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
      onLinked: (image) => linked = image,
    );
    _numbering.mark();
    _base = switch (linked) {
      final linked? => _LinkedBase(
        image.bytes,
        linked.places,
        _Sites(linked),
        _layouts(live, facts.layouts),
        {..._code.constants},
        _arguments,
        surroundings,
        bindings._words,
        _last.started!,
        _last.circles,
        demands,
        _code.symbols.length,
        _code._literals.length,
        surroundings.words.places,
      ),
      _ => null,
    };
    isAnew = _base != null;
    _store();
    return image;
  }

  /// Puts the code where it takes the least.
  void _store() {
    final place = _place, before = _codeFile;
    if (place == null) {
      for (final own in _kept.values) {
        own.packed;
      }
      return;
    }
    final path = '$place/code-${_files++}';
    void write() => _codeFile = _CodeFile.write(path, _kept.values);
    before == null ? write() : before.whole(write);
    before?.delete();
  }

  void _placeTables(_Emission emission) {
    _code._tables.clear();
    _kept.forEach((id, kept) {
      if (kept.table case final table?) {
        _code._placeTable(id, table, emission.symbol);
      }
    });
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
  void rest() {
    collectNext();
    // It looks at that only when something needs memory, and nothing does now.
    for (var i = 0; i < 6144; i++) {
      Uint8List(1 << 14);
    }
  }

  /// What holds for the program once it has what [changed].
  _Surroundings _around(
    ProgramFacts facts,
    Map<Declaration, BuiltFunction> functions,
    _Changed changed,
    AssetDemands? demands,
  ) {
    final last = _surroundings;
    if (_base != null &&
        last != null &&
        last.isolates == facts.startsIsolates &&
        (last.callsBack || !facts.servesHandles) &&
        changed.made.values.every(
          (own) =>
              last.words.has(own.words) &&
              (!own.entersC || last.thread != .linuxKernel) &&
              (last.threadWord != null ||
                  !own.callees.contains(setThreadValue)) &&
              (last.callsBack || !own.callees.contains(checkCallbackThread)),
        )) {
      return last;
    }
    final words = <BindingWord>{}, called = <Declaration>{};
    var setsThread = false, checksThread = false;
    for (final id in functions.keys) {
      final own = (changed.made[id] ?? _kept[id])!;
      words.addAll(own.words);
      if (own.entersC) called.addAll(own.callees);
      if (own.callees.isEmpty) continue;
      setsThread |= own.callees.contains(setThreadValue);
      checksThread |= own.callees.contains(checkCallbackThread);
    }
    final places = _surroundings?.words;
    return (
      thread: _code._callbackThread(
        hasCLibrary: _code._needsCLibrary(called, demands, isCommand: true),
      ),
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

  /// Makes the code of the functions [all] of what [changed].
  Future<void> _emit(
    _Emission emission,
    _Changed changed,
    List<Declaration> all,
  ) async {
    final ids = <Declaration>[], made = changed.made;
    for (final id in all) {
      final own = made[id]!;
      if (own.table == null) {
        ids.add(id);
      } else {
        own
          ..code = const []
          ..imports = const [];
      }
    }
    // Not all at once, for only some to be open.
    for (var first = 0; first < ids.length; first += _mostAtOnce) {
      final some = ids.sublist(first, min(ids.length, first + _mostAtOnce));
      final bodies = {for (final id in some) id: changed.take(id)};
      if (_surroundings!.callsBack) _code._nativeExits(bodies);
      final waiting = bodies.values.toList();
      bodies.clear();
      for (final function in await emission._finished(waiting)) {
        final names = {
          for (final (i, text) in function.texts.indexed)
            _Emission._textName(i): _code._literal(text),
        };
        made[some[function.place]]!
          ..code = [for (final f in function.code) f.renamed(names)]
          ..imports = function.imports;
      }
    }
  }

  static const _mostAtOnce = 1 << 14;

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
