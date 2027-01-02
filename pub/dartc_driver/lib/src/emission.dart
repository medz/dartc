part of '../dartc_driver.dart';

/// How many operations an isolate pays for itself with. What all functions
/// share goes to each one.
const _isolateSize = 1 << 12;

/// The code of the function at [place], and of the parts of its loops that
/// threads can run. Its texts have names that count from 0 in each function, so
/// it does not matter where that is done. No earlier function there needed the
/// services of [imports].
final class _Emitted(
  final int place,
  final List<Fragment> code,
  final List<Fragment> parts,
  final List<StringData> texts,
  final List<String> imports,
);

/// What is the same for all functions of a program that become machine code.
final class _Emitting({
  required final Target target,
  required final bool simplifies,

  required final LoweringPlan? inputs,
  required final CallbackThread thread,
  required final int? threadWord,
  required final Map<BindingWord, int> bindings,
  required final bool needsClassTags,
  required final bool everyAllocation,
  required final Map<Declaration, CEntry> entered,
  required final _ExportPlan? exports,
  required final bool returnsErrors,
  required final bool hostLinked,
  required final Map<String, int> isolated,

  /// How many arguments each call takes, if something checks that.
  required final Map<Declaration, int>? arities,

  /// Whether threads move bytes, and whether they share wide loops, which
  /// they do not in functions that run [onThreads].
  required final bool transfers,
  required final bool divides,
  required final bool dividesMoves,
  required final Set<Declaration> onThreads,

  /// The functions that threads without an isolate can run.
  required final Set<Declaration> heapless,

  /// Those of them that do without the heap even where they fail.
  required final Set<Declaration> ofThreads,

  /// Whether the code of each function is used apart from that of the others, so
  /// that it has to tell all services that it needs.
  final bool keepsEach = false,
});

/// How the bodies of one program become machine code. It has nothing else of
/// the compiler, so several isolates can each have one and do some of them.
final class _Emission(
  final _Emitting _program,

  /// The names of the functions of the program that something here refers to.
  final Map<Declaration, String> _symbols,

  /// What the heap has to know of the calls that something here makes.
  final HeapCalls? _heapCalls,
  final InitialGrant? _grant,
) implements _Server<_Share, List<_Emitted>> {
  /// The services that the code calls.
  var imports = <String>{};

  bool get transfers => _program.transfers;

  String symbol(Declaration id) {
    final _Emitting(:target, hostLinked: linked) = _program;
    if (_few(target, id, linked: linked) case final few?) {
      imports.add(_serviceSymbol(id));
      return few;
    }
    if (transfers && id == moveBytes) {
      return _serviceSymbol(moveMemory);
    }
    if (!_isService(id)) return _symbols[id] ?? _serviceSymbol(id);
    final name = _program.exports?.service(id) ?? _serviceSymbol(id);
    imports.add(name);
    return name;
  }

  /// As [symbol] for a function that no other thread helps.
  String _alone(Declaration id) {
    if (id != moveBytes) return symbol(id);
    if (transferFor(_program.target) case final own?) return own.symbol;
    imports.add(id.name);
    return id.name;
  }

  /// Whether the loops of [body] are yet to be settled.
  bool _settlesLate(MirFunction body) =>
      _program.simplifies && _heapCalls != null && !body.has(.chain);

  static String _textName(int number) => 'dartc.string.$number';

  _Emitted _finish(int place, MirFunction body) {
    if (!_program.keepsEach) return _emitted(place, body);
    final others = imports;
    imports = {};
    final own = _emitted(place, body);
    imports = others;
    return own;
  }

  _Emitted _emitted(int place, MirFunction body) {
    final texts = <StringData, String>{}, known = imports.length;
    final (lir, parts) = _lower(
      _settlesLate(body) ? body.settleLoops() : body,
      (text) => texts.putIfAbsent(text, () => _textName(texts.length)),
    );
    return _Emitted(
      place,
      emit(lir),
      [...parts.expand(emit)],
      [...texts.keys],
      [...imports.skip(known)],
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
      heapCalls: _heapCalls,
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
    final isHeapless = _program.heapless.contains(lir.declaration);
    assert(
      !isHeapless || _staysHeapless(lir, _program.heapless, _program.ofThreads),
    );
    return emitProgramFunction(
      _program.target,
      lir,
      symbol(lir.declaration),
      isHeapless && transfers ? _alone : symbol,
      isolated: _program.isolated,
      hostLinked: _program.hostLinked,
    );
  }

  /// The code of [bodies] in their order, and of the parts of their loops.
  /// Each body goes as soon as it is not needed. [literal] names a text for the
  /// whole program.
  Future<({List<Fragment> code, List<Fragment> parts})> all(
    Map<Declaration, MirFunction> bodies,
    String Function(StringData) literal,
  ) async {
    final waiting = bodies.values.toList();
    bodies.clear();
    final code = <Fragment>[], parts = <Fragment>[];
    for (final function in await _finished(waiting)) {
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

  @override
  List<_Emitted> answer(_Share request) {
    final _Share(:batch, :symbols, :heapCalls) = request;
    final emission = _Emission(_program, symbols, heapCalls, _grant);
    return [
      for (final (i, body) in batch.opened.indexed)
        emission._finish(batch.first + i, body),
    ];
  }

  @override
  InitialGrant? get result => _grant;

  _Share _shareOf(_Batch batch) {
    final names = batch.names;
    // One more shows whether the program has any.
    Set<Declaration> among(Set<Declaration> all) => {
      ...all.take(1),
      ...names.where(all.contains),
    };
    return _Share(
      batch,
      {for (final id in names) id: ?_symbols[id]},
      switch (_heapCalls) {
        null => null,
        final calls => (
          collecting: among(calls.collecting),
          retainingNothing: among(calls.retainingNothing),
        ),
      },
    );
  }

  /// The code of each of [bodies] in their order, which several isolates make
  /// if the program is large enough for two. Takes them all out of the list.
  Future<List<_Emitted>> _finished(List<MirFunction> bodies) async {
    final count = [
      _sizeOf(bodies) ~/ _isolateSize,
      Platform.numberOfProcessors,
      _mostIsolates,
    ].reduce(min);
    if (!_hasOthers || count < 2) {
      var packs = false;
      // Tests are small programs, and what is packed has to stay the same.
      assert(packs = true);
      return [
        for (final (i, body) in bodies.indexed)
          _finish(i, packs ? _Batch.of([body], 0).opened.single : body),
      ];
    }
    final all = List<_Emitted?>.filled(bodies.length, null);
    final isolates = await _Isolates.start<_Share, List<_Emitted>>(
      count,
      _Emission(_program, const {}, null, _grant),
    );
    final waiting = <_Batch>[];
    var first = 0, sent = 0;
    while (first < bodies.length || waiting.isNotEmpty || sent > 0) {
      if (waiting.isNotEmpty && !isolates.areBusy) {
        isolates.send(_shareOf(waiting.removeLast()));
        sent++;
      } else if (first < bodies.length) {
        // Packed, all that waits takes little.
        waiting.add(.of(bodies, first));
        first = waiting.last.end;
        if (first == bodies.length) {
          bodies.clear();
          first = 0;
          collectNext();
        }
      } else {
        for (final function in await isolates.next()) {
          all[function.place] = function;
        }
        sent--;
      }
    }
    for (final grant in (await isolates.stop()).whereType<InitialGrant>()) {
      _grant!.join(grant);
    }
    return all.nonNulls.toList();
  }
}

/// Functions for an isolate to finish, and what it has to know of all that they
/// refer to.
final class _Share(
  final _Batch batch,
  final Map<Declaration, String> symbols,
  final HeapCalls? heapCalls,
);
