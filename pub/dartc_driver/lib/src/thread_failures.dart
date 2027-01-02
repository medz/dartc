part of '../dartc_driver.dart';

/// Makes the functions that threads without an isolate run where some code can
/// fail. Nothing there can throw, so what fails tells why and ends the process.
/// The rest of the program keeps its own functions. It shares with the threads
/// those that cannot fail and come to an end soon: others look in an isolate
/// whether that has to end, and can share their work with more threads.
final class _ThreadFunctions(
  final Map<Declaration, MirFunction> _bodies,
  final ProgramFacts _facts,

  /// Those that are without the heap for the whole program.
  final Set<Declaration> _heapless,
) {
  /// Whether an isolate runs the rest of the program, and none all of it.
  late final bool _hasRuntime = !_facts.heapless.containsKey(_facts.start);

  /// The functions that threads reach, with the place in each block from which
  /// on it does what a thread cannot do, for it is about to fail.
  final _ends = <Declaration, Map<BlockId, int>>{};

  /// Those that differ for threads, or call one that does.
  final _changed = <Declaration>{};

  /// Whether each function that is called right before a failure could be marked
  /// as heapless.
  final _isFit = <Declaration, bool>{};

  /// Changes the [entries] of threads, which nothing else calls, and adds what
  /// they need. Gives all that they reach. Throws a [CompileFailure] if one of
  /// them does more than to fail where a thread cannot go on.
  Iterable<Declaration> make(List<Declaration> entries) {
    for (final pending = [...entries]; pending.isNotEmpty;) {
      final id = pending.removeLast();
      if (_ends.containsKey(id)) continue;
      final body = _bodies[id]!, ends = _ends[id] = _endsIn(body);
      for (final block in body.blocks) {
        pending.addAll(
          _callsOf(block, ends[block.id]).where(_bodies.containsKey),
        );
      }
    }
    final problems = [
      for (final MapEntry(key: id, value: ends) in _ends.entries)
        if (_lostOf(_bodies[id]!, ends) case final what?)
          _tell(
            (path: [id], what: '$what when it is about to fail'),
            _facts,
            _hasRuntime ? 'runs in a thread' : 'is heapless',
          ),
    ];
    if (problems.isNotEmpty) throw CompileFailure(problems);
    final repeated = _repeated(_bodies);
    for (final MapEntry(key: id, value: ends) in _ends.entries) {
      if (ends.isNotEmpty ||
          !_heapless.contains(id) &&
              (repeated.contains(id) ||
                  _bodies[id]!.dominators.loops.isNotEmpty)) {
        _changed.add(id);
      }
    }
    for (var known = -1; known != _changed.length;) {
      known = _changed.length;
      for (final id in _ends.keys) {
        if (_bodies[id]!.blocks.any(
          (b) => _callsOf(b, null).any(_changed.contains),
        )) {
          _changed.add(id);
        }
      }
    }
    final names = {
      for (final id in _ends.keys)
        id: !_hasRuntime || !_changed.contains(id) || entries.contains(id)
            ? id
            : Declaration(library: id.library, name: '${id.name} in a thread'),
    };
    for (final id in _changed) {
      final name = names[id]!;
      _bodies[name] = _changedFor(name, _bodies[id]!, _ends[id]!, names);
    }
    return names.values;
  }

  static Iterable<Declaration> _callsOf(BasicBlock<MirOp> block, int? end) => [
    for (final (_, op) in block.definitions.take(
      end ?? block.definitions.length,
    ))
      if (op case StaticCall(:final target)) target,
  ];

  Map<BlockId, int> _endsIn(MirFunction body) {
    final failing = _failing(body.blocks, (b) => failureIn(b) != null);
    return {
      for (final block in body.blocks)
        if (failing.contains(block.id)) block.id: ?_endOf(block),
    };
  }

  /// Where [block], which leads to a failure, needs more than a thread has. If
  /// it does not, another block or a function that it calls does.
  int? _endOf(BasicBlock<MirOp> block) {
    final at = block.definitions.indexWhere(
      (d) => switch (d.$2) {
        StaticCall(:final target) when _bodies.containsKey(target) =>
          endings.contains(target) ||
              !(_isFit[target] ??=
                  _HeaplessWalk(target, .onThread, _bodies).problem == null),
        final op => _heapFault(op, .onThread, _bodies) != null,
      },
    );
    return at >= 0
        ? at
        : block.end is Catch
        ? block.definitions.length - 1
        : null;
  }

  /// What others would see of the code of [body] from [ends] on, if anything. A
  /// thread leaves that out, and may leave out only how an error is made.
  String? _lostOf(MirFunction body, Map<BlockId, int> ends) {
    final seen = <Declaration>{}, after = <BlockId>{};
    String? lost(MirFunction body, Iterable<(ValueId, MirOp)> definitions) {
      for (final (_, op) in definitions) {
        if (_seenOf(body, op) case final what?) return what;
        for (final next in op.callees.map((id) => _bodies[id]).nonNulls) {
          if (!seen.add(next.declaration)) continue;
          for (final block in next.blocks) {
            if (lost(next, block.definitions) case final what?) return what;
          }
        }
      }
      return null;
    }

    for (final pending = [...ends.entries]; pending.isNotEmpty;) {
      final MapEntry(key: id, value: from) = pending.removeLast();
      final block = body.blockTable[id]!;
      if (lost(body, block.definitions.skip(from)) case final what?) {
        return what;
      }
      for (final edge in block.end.edges) {
        if (after.add(edge.block)) pending.add(MapEntry(edge.block, 0));
      }
    }
    return null;
  }

  /// What others see of [op] in [body]. The libraries also ask the system and
  /// call functions of objects to make the text of an error.
  static String? _seenOf(MirFunction body, MirOp op) {
    final isOwn = _isOfProgram(body.declaration);
    final writes = isOwn || _ofMemory.contains(body.declaration.library)
        ? 'writes to memory'
        : null;
    return switch (op) {
      // What nothing catches is written as an error, and the thread does that.
      StaticCall(target: consoleLine) || WriteString(error: false) => 'prints',
      StaticCall(target: openThread || awaitThread) =>
        'starts or joins a thread',
      // Other objects can have the memory here too, as a struct does.
      WriteSpan() || FillSpan() || CopySpan() || WriteShared() => writes,
      StaticCall(target: compareExchange) => writes,
      // The name goes on with how the arguments come.
      StaticCall(target: Declaration(library: 'dart:ffi', :final name))
          when name.startsWith('_externalBuffer') =>
        'makes a list on memory',
      StaticCall(target: Declaration(:final library))
          when isOwn && const {'dart:io', 'dart:isolate'}.contains(library) =>
        'uses $library',
      ForeignCall() when isOwn => 'calls a function of C',
      Invoke() when isOwn => 'calls what only a run tells',
      _ => null,
    };
  }

  static const _ofMemory = {'dart:ffi', 'dartc:memory', 'dartc:thread'};

  MirFunction _changedFor(
    Declaration name,
    MirFunction body,
    Map<BlockId, int> ends,
    Map<Declaration, Declaration> names,
  ) {
    var value = body.valueLimit;
    MirOp named(MirOp op) => switch (op) {
      StaticCall(:final target) when _changed.contains(target) => StaticCall(
        names[target]!,
        op.arguments,
        signature: op.signature,
        writes: op.writes,
        classTag: op.classTag,
        fails: op.fails,
      ),
      _ => op,
    };
    BasicBlock<MirOp> changed(BasicBlock<MirOp> block) {
      final end = ends[block.id];
      final kept = [
        for (final (id, op) in block.definitions.take(
          end ?? block.definitions.length,
        ))
          (id, named(op)),
      ];
      if (end == null) return block.changed(definitions: kept);
      final text = ValueId(value++), call = ValueId(value++);
      return BasicBlock<MirOp>(
        block.id,
        block.parameters,
        [
          ...kept,
          (text, StringLiteral(_report(body, block, end))),
          (call, StaticCall(failThread, [text], fails: true)),
        ],
        Stop(call),
        cold: true,
      );
    }

    return MirFunction(
      name,
      body.blocks.map(changed),
      signature: body.signature,
    );
  }

  /// What is known of the failure that [block] of [body] leads to from [end] on.
  String _report(MirFunction body, BasicBlock<MirOp> block, int end) {
    final blocks = {for (final b in body.blocks) b.id: b};
    final way = <(ValueId, MirOp)>[], seen = <BlockId>{};
    for (BasicBlock<MirOp>? b = block; b != null && seen.add(b.id);) {
      way.addAll(b.definitions);
      b = blocks[b.end.edges.firstOrNull?.block];
    }
    String? text;
    for (final (_, op) in way) {
      // An object with a message gets that before a throw.
      text =
          switch (op) {
            StaticCall(:final target) => _facts.failures[target]?.text,
            ConstantReference(:final symbol) => _facts.constants[symbol]?.text,
            _ => null,
          } ??
          text;
    }
    final out = StringBuffer(
      'Unhandled exception${_hasRuntime ? ' in a thread' : ''}:\n',
    )..writeln(text ?? 'An error');
    if (_facts.places[body.declaration] case (:final name, :final at)?) {
      final file = at.path.split(RegExp(r'[/\\]')).last;
      out.writeln('#0 $name ($file:${at.line})');
    }
    return '$out';
  }
}
