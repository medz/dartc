part of 'formal.dart';

/// Only the two user bodies are read. Supply a private, one-argument
/// decimal sink to exercise the last projection without a library body.
Future<void> _checkBatches(StringBuffer out) async {
  final user = await _userMir('test/parallel/output.dart');
  MirFunction body(String name) =>
      user.values.singleWhere((f) => f.declaration.name == name).optimize();
  final original = body('main'), display = body('display');
  final sink = display.callees.singleWhere(
    (d) => d != parseArgument && d != commandError,
  );
  const v = ValueId.new;
  final writer = MirFunction(sink, [
    BasicBlock(
      BlockId(0),
      [v(0)],
      [
        (v(1), StaticCall(decimalLine, [v(0)])),
        (v(2), NullLiteral()),
      ],
      Return(v(2)),
    ),
  ]);
  _checkVoidExits(out, display, writer);
  var checked = 0;
  final rand = Random(364);
  for (final (start, stop, stride) in [
    (3, 1614, 4),
    (0, 2, 1),
    (5, 20, 2),
    for (var i = 0; i < 4; i++) (rand.nextInt(4), 18 + rand.nextInt(9), 2 + i),
  ]) {
    final caller = _progression(original, start, stop, stride);
    final loop = repeatedCall(caller)!;
    _checkSchedule(out, caller, loop, display.declaration, start, stop, stride);
    final inputs = CallInputs(_byDeclaration([caller, display, writer]), [
      caller.declaration,
    ]);
    for (final target in Target.values) {
      final linux = target != Target.macosArm64;
      final plan = lineCommand(inputs, linux: linux, vector: true)!;
      final producer = plan.producers.values.single;
      if (checked == 0) _projectedLine(out, display, producer, sink);
      final arities = {
        ...plan.arities,
        display.declaration: 1,
        parseArgument: 2,
        commandError: 1,
      };
      verifyLir(plan.entry, arities);
      verifyMir(producer, .functionOptimization, arities, closed: true);
      final image = target == Target.linuxX64
          ? compileFunction(plan.entry, 'command', (d) => d.name)
          : arm.compileFunction(plan.entry, 'command', (d) => d.name);
      for (final name in ['isatty', 'write', display.declaration.name]) {
        image.relocations.singleWhere((r) => r.kind.isCall && r.symbol == name);
      }
      for (final seed in [0, -1, rand.nextInt(1 << 31)]) {
        _batchTrace(
          out,
          target,
          plan.entry,
          producer,
          inputs,
          loop.count,
          seed,
        );
        checked++;
      }
    }
  }
  _refuseBatches(original, display, writer);
  _rewrote(checked, 'batches of decimal lines');
}

MirFunction _progression(
  MirFunction source,
  int start,
  int stop,
  int stride, {
  bool changing = false,
}) {
  const v = ValueId.new;
  final constants = {v(1): start, v(3): stop, v(6): stride};
  return source.withBlocks([
    for (final b in source.blocks)
      BasicBlock(
        b.id,
        b.parameters,
        [
          for (final (id, op) in b.definitions)
            (
              id,
              switch (op) {
                IntLiteral() => IntLiteral(constants[id]!),
                StaticCall(:final target) when changing => StaticCall(target, [
                  v(2),
                ]),
                _ => op,
              },
            ),
        ],
        b.end,
        cold: b.cold,
      ),
  ]);
}

void _checkSchedule(
  StringBuffer out,
  MirFunction source,
  FixedCall loop,
  Declaration target,
  int start,
  int stop,
  int stride,
) {
  if (loop.call.target != target || loop.literals.isNotEmpty) {
    throw StateError('Wrong input to producer.');
  }
  final code = _leanBlocks(
    source,
    (op) => switch (op) {
      IntLiteral(:final value) => '(.lit $value)',
      IntLess() => '(.other 0 ${_values(mirInputs(op))})',
      NullLiteral() => '(.other 1 [])',
      IntAdd(:final left, :final right) =>
        '(.add ${left.index} ${right.index})',
      StaticCall(:final arguments) => '(.call ${_values(arguments)})',
      _ => throw StateError('Unexpected counted operation $op'),
    },
  );
  final args = _values(loop.call.arguments);
  void check(int count, String actual, bool ok) => out.writeln(
    'example : batches.schedule $code ⟨$start,$stop,$stride,$count⟩ $actual = $ok := by decide +kernel',
  );
  check(loop.count, args, true);
  check(loop.count - 1, args, false);
  check(loop.count + 1, args, false);
  check(loop.count, '[2]', false);
}

void _projectedLine(
  StringBuffer out,
  MirFunction f,
  MirFunction g,
  Declaration sink,
) {
  final atoms = <MirOp, int>{};
  String encode(MirOp op) {
    final tag = switch (op) {
      NullLiteral() => 1,
      StaticCall(:final target) when target == sink => 2,
      _ => atoms.putIfAbsent(op, () => 3 + atoms.length),
    };
    return '(.other $tag ${_values(mirInputs(op))})';
  }

  final prefix = 'batches.producer ${_leanBlocks(f, encode)}';
  void check(MirFunction candidate, bool ok) => out.writeln(
    'example : $prefix ${_leanBlocks(candidate, encode)} = $ok := by decide +kernel',
  );
  check(g, true);
  check(f, false);
  check(
    g.withBlocks([
      for (final b in g.blocks)
        if (b.definitions.any((d) => d.$2 is IntAnd))
          BasicBlock(
            b.id,
            b.parameters,
            b.definitions,
            Return(g.parameters.first),
          )
        else
          b,
    ]),
    false,
  );
}

void _refuseBatches(MirFunction f, MirFunction display, MirFunction writer) {
  for (final g in [
    _progression(f, 3, 9, 2, changing: true),
    _progression(f, 0, 3, 0),
    _progression(f, 1, 0x7fffffffffffffff, 3),
  ]) {
    if (repeatedCall(g) != null) {
      throw StateError('Nonconstant invocation was batched.');
    }
  }
  final unsafe = display.withBlocks([
    for (final b in display.blocks)
      BasicBlock(b.id, b.parameters, [
        for (final (id, o) in b.definitions)
          (id, o is IntAnd ? IntAdd(o.left, o.right) : o),
      ], b.end),
  ]);
  final inputs = CallInputs(_byDeclaration([f, unsafe, writer]), [
    f.declaration,
  ]);
  if (lineCommand(inputs, linux: false, vector: true) != null) {
    throw StateError('Unbounded result aliases a command error.');
  }
}

/// Observe calls and byte ranges in the emitted entry and its actual callee.
/// A short write is followed by an interruption, then by the rest.
typedef _Flush = ({
  int calls,
  List<({int fd, List<int> bytes, int sent})> requests,
});

void _batchTrace(
  StringBuffer out,
  Target target,
  LirFunction entry,
  MirFunction producer,
  CallInputs inputs,
  int count,
  int seed,
) {
  final linux = target != Target.macosArm64;
  final m = _HeapTrace(target == Target.linuxX64 ? 1 : 4, linux, open: false);
  final constants = <String, int>{};
  String literal(String value) {
    final address = 1 << 21 | (constants.length * 256);
    constants[value] = address;
    final bytes = utf8.encode(value);
    m.store(address, bytes.length);
    for (final (i, b) in bytes.indexed) {
      m.store(address + 8 + i, b, 1);
    }
    return value;
  }

  final name = producer.declaration;
  m.constants = constants;
  m.code[entry.declaration] = entry;
  m.code[name] = producer.lower(
    inputs: inputs,
    literal: literal,
    argumentVector: true,
  );
  m.code[parseArgument] = parseCommandInteger();
  m.code[commandError] = failCommand(resources: false, returnToOwner: true);
  const argv = 1 << 19, arg = 1 << 20;
  m.store(argv + 8, arg);
  for (final (i, b) in [...'$seed'.codeUnits, 0].indexed) {
    m.store(arg + i, b, 1);
  }
  final terminal = count < 12 && seed == 0;
  final answer = (seed * 7 + 5) & 0xffffffff;
  var calls = 0;
  m.afterCall = (id, args, value) {
    if (id == name) {
      final base = args.single;
      if (m.load(base) != 1 ||
          m.load(base + 8) != argv + 8 ||
          value != answer) {
        throw StateError('Changed command argument or result.');
      }
      calls++;
    }
  };
  final flushes = <_Flush>[];
  m.system = _batchWriter(m, terminal, flushes, () {
    final n = calls;
    calls = 0;
    return n;
  });
  final status = m.call(entry.declaration, [2, argv]);
  if (calls != 0 || flushes.isEmpty) throw StateError('Lost pending output.');
  String check(int n, int code) =>
      'batches.check $answer $n $terminal ${'$answer'.codeUnits} ${_encodeFlushes(flushes)} $code';
  void emit(int n, int code, bool ok) =>
      out.writeln('example : ${check(n, code)} = $ok := by decide +kernel');
  emit(count, status, true);
  if (count == 2 && seed == 0) {
    emit(count - 1, status, false);
    emit(count, 1, false);
    final last = flushes.last.requests.last;
    last.bytes[0] ^= 1;
    emit(count, status, false);
    last.bytes[0] ^= 1;
    flushes.last.requests.removeLast();
    emit(count, status, false);
  }
}

int Function(String, List<int>) _batchWriter(
  _HeapTrace m,
  bool tty,
  List<_Flush> groups,
  int Function() calls,
) {
  const errno = 1 << 23;
  var writes = 0;
  return (name, args) {
    switch (name) {
      case 'signal':
        if (!m.linux || args.first != 13 || args.last != 1) {
          throw StateError('Wrong pipe policy.');
        }
        return 0;
      case 'isatty':
        if (args.single != 1) throw StateError('Wrong terminal.');
        return tty ? 1 : 0;
      case 'write':
        final n = calls();
        if (n > 0) groups.add((calls: n, requests: []));
        final [fd, start, size] = args;
        if (size <= 0 ||
            start < _HeapTrace.frame - 16 - 3968 ||
            start + size > _HeapTrace.frame - 16) {
          throw StateError('Invalid stack slice.');
        }
        final bytes = [for (var j = 0; j < size; j++) m.load(start + j, 1)];
        final sent = switch (writes++) {
          0 when size < 200 => 1,
          1 when size < 200 => -1,
          _ => size,
        };
        groups.last.requests.add((fd: fd, bytes: bytes, sent: max(sent, 0)));
        return sent;
      case '__errno_location' || '__error':
        m.store(errno, 4, 4);
        return errno;
      default:
        throw StateError('Unexpected call $name');
    }
  };
}

String _encodeFlushes(List<_Flush> groups) {
  final rows = <String>[];
  for (final f in groups) {
    final calls = <String>[];
    for (final r in f.requests) {
      calls.add('⟨${r.fd},${r.bytes},${r.sent}⟩');
    }
    rows.add('⟨${f.calls},[${calls.join(',')}]⟩');
  }
  return '[${rows.join(',')}]';
}
