part of 'formal.dart';

/// Interpret the emitted service LIR with distinct words for the record,
/// thread, entry, arguments and result. TLC interleaves the two traces.
final class _ThreadTrace(final int arity, final String mode) {
  static const _record = 100, _entry = 101, _thread = 102, _result = 103;
  static const _target = (library: 'formal', name: 'target');
  final _caller = <String>[], _child = <String>[];
  late final _body = MirFunction(_target, [
    BasicBlock(
      BlockId(0),
      [for (var i = 0; i < arity; i++) ValueId(i)],
      [(ValueId(arity), IntLiteral(0))],
      Return(ValueId(arity)),
    ),
  ]);

  String run() {
    final status = _run(launchWorker(), [
      _record,
      _entry,
      mode == 'small' ? 1 : 0,
    ], _caller);
    _caller.add('second');
    final result = _run(awaitWorker(), [_record, status], _caller);
    if (!_caller.contains('abort') && result != _result) {
      throw StateError('The join lost the result.');
    }
    String sequence(List<String> events) =>
        '<<${events.map((e) => '"$e"').join(', ')}>>';
    return '[mode |-> "$mode", arity |-> $arity, caller |-> ${sequence(_caller)}, '
        'worker |-> ${sequence(_child)}]';
  }

  int _work(List<String> events) {
    final entry = workerEntry(_self, _body);
    final result = _run(entry, [_record], events);
    if (result != 0) throw StateError('Worker returned a non-null pointer.');
    events.add('return');
    return result;
  }

  int _run(LirFunction fn, List<int> args, List<String> events) {
    final values = {for (final (i, v) in fn.parameters.indexed) v: args[i]};
    int read(ValueId v) => values[v]!;
    var block = fn.blocks.first;
    final seen = <BlockId>{};
    while (seen.add(block.id)) {
      for (final (id, op) in block.definitions) {
        final inputs = operandsOf(op).map(read).toList();
        values[id] = switch (op) {
          ConstI64(:final bits) => bits,
          ZeroExtendI32() => inputs.single.toUnsigned(32),
          LoadWord(width: .word, :final offset) when inputs.single == _record =>
            _load(fn.declaration, offset, events),
          StoreWord(width: .word, offset: 8)
              when inputs.first == _record && inputs.last == _result =>
            _event(events, 'publish', 0),
          CallAddress() when inputs.first == _entry && inputs.last == _record =>
            _work(events),
          CallDirect(:final target) => _call(target, inputs, events),
          _ => throw StateError('Unexpected thread operation $op'),
        };
      }
      final end = block.end;
      if (end is Return) return read(end.value);
      final branch = end as Branch;
      final to = read(branch.condition) != 0 ? branch.yes : branch.no;
      block = fn.blocks.singleWhere((b) => b.id == to.block);
    }
    throw StateError('A thread service did not terminate.');
  }

  int _load(Declaration fn, int offset, List<String> events) {
    if (fn == _self && offset > 0 && offset % 8 == 0) return offset ~/ 8;
    if (offset == 0) return _event(events, 'handle', _thread);
    if (offset == 8) return _event(events, 'read', _result);
    throw StateError('Unexpected record offset $offset');
  }

  int _call(Declaration fn, List<int> args, List<String> events) {
    if (fn == _target &&
        args.length == arity &&
        args.indexed.every((p) => p.$2 == p.$1 + 1)) {
      return _event(events, 'first', _result);
    }
    // A C int leaves the upper half of its register unspecified.
    const upper = 1 << 32;
    if (fn.library == 'libc') {
      switch ((fn.name, args)) {
        case ('pthread_create', [_record, 0, _entry, _record]):
          if (mode == 'failure') return _event(events, 'failure', upper + 11);
          _work(_child);
          return _event(events, 'create', upper);
        case ('pthread_join', [_thread, 0]):
          if (mode == 'broken') return _event(events, 'broken', upper + 22);
          return _event(events, 'join', upper);
        case ('abort', []):
          return _event(events, 'abort', 0);
      }
    }
    throw StateError('Unexpected call to $fn with $args');
  }

  int _event(List<String> events, String name, int value) {
    events.add(name);
    return value;
  }
}

Future<void> _checkThreads(String lean) async {
  final work = Directory('$lean/.lake/threads')..createSync(recursive: true);
  final traces = [
    for (final mode in ['success', 'failure', 'small', 'broken'])
      for (final arity in [0, 1, 2, 6, 8]) _ThreadTrace(arity, mode).run(),
  ];
  File('${work.path}/Traces.tla').writeAsStringSync(
    '---- MODULE Traces ----\n'
    'Runs == {\n${traces.join(',\n')}\n}\n====\n',
  );
  for (final name in ['Threads.tla', 'Threads.cfg']) {
    File('formal/$name').copySync('${work.path}/$name');
  }
  await _run([
    'java',
    '-XX:+UseParallelGC',
    '-cp',
    await setup.tlc(),
    'tlc2.TLC',
    '-cleanup',
    'Threads',
  ], work.path);
  stdout.writeln(
    'TLC accepts the interleavings of ${traces.length} native thread traces.',
  );
}
