part of '../dartc_driver.dart';

/// How many operations an isolate pays for itself with. What all functions
/// share goes to each one.
const _isolateSize = 1 << 12;

/// Each isolate has a heap of its own, so more of them take more memory.
const _mostIsolates = 8;

/// The code of the function at `place`, and of the parts of its loops that
/// threads can run. Its texts have names that count from 0 in each function, so
/// it does not matter where that is done. No earlier function there needed the
/// services of `imports`.
typedef _Emitted = ({
  int place,
  List<Fragment> code,
  List<Fragment> parts,
  List<StringData> texts,
  List<String> imports,
});

/// What is the same for all functions of a program that become machine code.
typedef _Emitting = ({
  Target target,
  bool simplifies,
  HeapCalls? heapCalls,
  LoweringPlan? inputs,
  CallbackThread thread,
  int? threadWord,
  Map<BindingWord, int> bindings,
  bool needsClassTags,
  bool everyAllocation,
  Map<Declaration, CEntry> entered,
  _ExportPlan? exports,
  bool returnsErrors,
  bool hostLinked,

  /// Whether every root is in a frame while the collector runs.
  bool frameRoots,
  Map<String, int> isolated,

  /// How many arguments each call takes, if something checks that.
  Map<Declaration, int>? arities,

  /// Whether threads move bytes, and whether they share wide loops, which
  /// they do not in functions that run [onThreads].
  bool transfers,
  bool divides,
  bool dividesMoves,
  Set<Declaration> onThreads,
});

/// How the bodies of one program become machine code. It has nothing else of
/// the compiler, so several isolates can each have one and do some of them.
final class _Emission(
  final _Emitting _program,

  /// The names of the functions of the program that something here refers to.
  final Map<Declaration, String> _symbols,
  final InitialGrant? _grant,
) {
  /// The services that the code calls.
  final imports = <String>{};

  bool get transfers => _program.transfers;

  String symbol(Declaration id) {
    if (transfers && id == moveBytes) {
      return _serviceSymbol(moveMemory);
    }
    if (!_isService(id)) return _symbols[id] ?? _serviceSymbol(id);
    final name = _program.exports?.service(id) ?? _serviceSymbol(id);
    imports.add(name);
    return name;
  }

  static String _textName(int number) => 'dartc.string.$number';

  _Emitted _finish(int place, MirFunction body) {
    final texts = <StringData, String>{}, known = imports.length;
    final (lir, parts) = _lower(
      body,
      (text) => texts.putIfAbsent(text, () => _textName(texts.length)),
    );
    return (
      place: place,
      code: emit(lir),
      parts: [...parts.expand(emit)],
      texts: [...texts.keys],
      imports: [...imports.skip(known)],
    );
  }

  /// The words that [body] becomes, and the parts of its loops.
  (LirFunction, List<LirFunction>) _lower(
    MirFunction body,
    String Function(StringData) literal,
  ) {
    final id = body.declaration, exports = _program.exports;
    final lir = body.lower(
      literal: literal,
      symbol: symbol,
      callbackThread: _program.thread,
      threadWord: _program.threadWord,
      bindings: _program.bindings,
      needsClassTags: _program.needsClassTags,
      everyAllocation: _program.everyAllocation,
      heapCalls: _program.heapCalls,
      inputs: _program.inputs,
      entry: _program.entered[id],
      returnsErrors: _program.returnsErrors,
    );
    if (!_program.simplifies) return (exports?.order(lir) ?? lir, const []);
    final isa = isaOf(_program.target);
    final division = _program.divides && !_program.onThreads.contains(id)
        ? LoopDivision(
            _transferBytes,
            _serviceSymbol,
            (part) => integerFrameBound(part, isa.registers) <= _taskStackBytes,
            owner: symbol(id),
            moves: _program.dividesMoves,
          )
        : null;
    final wide = widenLoops(lir, orders: isa.laneOrders, division: division);
    return (exports?.order(wide) ?? wide, division?.parts ?? const []);
  }

  List<Fragment> emit(LirFunction lir) {
    if (_program.arities case final arities?) verifyLir(lir, arities);
    _grant?.inspect(lir);
    final fragments = emitProgramFunction(
      _program.target,
      lir,
      symbol(lir.declaration),
      symbol,
      isolated: _program.isolated,
      hostLinked: _program.hostLinked,
      frameRoots: _program.frameRoots,
    );
    assert(
      !_program.frameRoots ||
          fragments.every(
            (f) => f.safepoints.every((p) => p.registers.isEmpty),
          ),
    );
    return fragments;
  }

  /// The code of [bodies] in their order, and of the parts of their loops.
  /// Each body goes as soon as it is not needed. [literal] names a text for the
  /// whole program.
  Future<({List<Fragment> code, List<Fragment> parts})> all(
    Map<Declaration, MirFunction> bodies,
    String Function(StringData) literal,
  ) async {
    final all = List<_Emitted?>.filled(bodies.length, null);
    await for (final function in _inIsolates(bodies)) {
      all[function.place] = function;
    }
    final code = <Fragment>[], parts = <Fragment>[];
    for (final function in all.nonNulls) {
      final names = {
        for (final (i, text) in function.texts.indexed)
          _textName(i): literal(text),
      };
      imports.addAll(function.imports);
      code.addAll(function.code.map((f) => f.renamed(names)));
      parts.addAll(function.parts.map((f) => f.renamed(names)));
    }
    return (code: code, parts: parts);
  }

  /// Finishes [bodies] in any order. A program that is too small for two
  /// isolates stays in this one.
  Stream<_Emitted> _inIsolates(Map<Declaration, MirFunction> bodies) async* {
    final size = bodies.values.fold(
      0,
      (sum, body) =>
          body.blocks.fold(sum, (sum, b) => sum + b.definitions.length),
    );
    final count = [
      size ~/ _isolateSize,
      Platform.numberOfProcessors,
      _mostIsolates,
    ].reduce(min);
    final ids = bodies.keys.toList(growable: false);
    if (count < 2) {
      var packs = false;
      // Tests are small programs, and what is packed has to stay the same.
      assert(packs = true);
      for (final (place, id) in ids.indexed) {
        var body = bodies.remove(id)!;
        if (packs) {
          final forms = PackedForms();
          body = forms.pack(body).open(forms.operations);
        }
        yield _finish(place, body);
      }
      return;
    }
    final shares = List.generate(count, (_) => _Share());
    for (final (place, id) in ids.indexed) {
      shares
          .reduce((a, b) => b._size < a._size ? b : a)
          .add(place, bodies.remove(id)!);
    }
    final finished = ReceivePort();
    final done = Future.wait([
      for (final share in shares)
        _isolated(
          _Emission(_program, share.named(_symbols), _grant),
          share._functions,
          share._forms.operations,
          finished.sendPort,
        ),
    ]);
    // No more come from an isolate that failed.
    done.ignore();
    unawaited(done.then((_) {}, onError: (_) => finished.close()));
    yield* finished.cast<_Emitted>().take(ids.length);
    for (final grant in (await done).nonNulls) {
      _grant!.join(grant);
    }
  }

  /// Sends each function as soon as it is finished, so what is done takes no
  /// room there. This has nothing around it that would go to the isolate too.
  static Future<InitialGrant?> _isolated(
    _Emission emission,
    List<(int, PackedFunction)> functions,
    List<MirOp> operations,
    SendPort finished,
  ) => Isolate.run(() {
    for (final (place, function) in functions) {
      finished.send(emission._finish(place, function.open(operations)));
    }
    return emission._grant;
  });
}

/// The functions that go to one isolate.
final class _Share() {
  final _forms = PackedForms();
  final _functions = <(int, PackedFunction)>[];
  int _size = 0;

  void add(int place, MirFunction body) {
    final packed = _forms.pack(body);
    _functions.add((place, packed));
    _size += packed.size;
  }

  /// What [symbols] has for these functions and for all that they refer to.
  Map<Declaration, String> named(Map<Declaration, String> symbols) => {
    for (final (_, body) in _functions)
      body.declaration: ?symbols[body.declaration],
    for (final op in _forms.operations)
      for (final id in op.callees) id: ?symbols[id],
  };
}
