part of 'formal.dart';

/// A conversion in one block and its use after a jump. The argument
/// passed to the writer must be the original integer, never a view.
void _lineCalls(StringBuffer out) {
  const id = (library: 'test', name: 'render');
  const v = ValueId.new;
  final atoms = <MirOp, int>{};
  String encode(MirOp op) {
    final tag = switch (op) {
      IntToString() => 0,
      StaticCall(target: consoleLine) => 1,
      StaticCall(target: decimalLine) => 2,
      _ => atoms.putIfAbsent(op, () => 3 + atoms.length),
    };
    return '(.other $tag ${_values(mirInputs(op))})';
  }

  MirFunction source([MirOp? other]) => MirFunction(id, [
    BasicBlock(
      BlockId(0),
      [v(0), v(1)],
      [(v(2), IntToString(v(1)))],
      Jump(Edge(BlockId(1))),
    ),
    BasicBlock(BlockId(1), [], [
      if (other != null) (v(4), other),
      (v(3), StaticCall(consoleLine, [v(2)])),
    ], Return(v(3))),
  ]);

  final f = source();
  final changed = decimalOutputs([f])[id]!;
  verifyMir(f, .frontend, {consoleLine: 1});
  verifyMir(changed, .functionOptimization, {decimalLine: 1});
  final check = 'lines.accepts ${_leanBlocks(f, encode)}';
  final actual = _leanBlocks(changed, encode);
  out.writeln('example : $check $actual = true := by decide +kernel');
  final wrong = changed.withBlocks([
    changed.blocks.first,
    BasicBlock(BlockId(1), [], [
      (v(3), StaticCall(decimalLine, [v(0)])),
    ], Return(v(3))),
  ]);
  out.writeln(
    'example : $check ${_leanBlocks(wrong, encode)} = false := by decide +kernel',
  );
  MirFunction again(MirFunction body) => body.withBlocks([
    body.blocks.first,
    BasicBlock(
      BlockId(1),
      [],
      body.blocks.last.definitions,
      Jump(Edge(BlockId(1))),
    ),
  ]);

  if (decimalOutputs([again(f)]).isNotEmpty) {
    throw StateError('A single conversion could repeat inside a loop.');
  }
  out.writeln(
    'example : lines.accepts ${_leanBlocks(again(f), encode)} '
    '${_leanBlocks(again(changed), encode)} = false := by decide +kernel',
  );
  for (final op in [
    StaticCall(consoleLine, [v(2)]),
    StaticCall((library: 'test', name: 'observe'), [v(2)]),
    FunctionReference(consoleLine),
  ]) {
    final used = source(op);
    if (decimalOutputs([used]).isNotEmpty) {
      throw StateError('Shared console view or indirect sink was specialized.');
    }
    out.writeln(
      'example : lines.accepts ${_leanBlocks(used, encode)} $actual = false := by decide +kernel',
    );
  }
}

/// Exercise the real write loop, including retries without progress.
int _lineWrites(StringBuffer out) {
  var checked = 0;
  for (final target in Target.values) {
    final linux = target != Target.macosArm64;
    final fn = writeDecimalLine(linux: linux);
    verifyLir(fn, {
      for (final (name, arity) in [
        ('write', 3),
        ('poll', 3),
        (linux ? '__errno_location' : '__error', 0),
        if (linux) ...[('perror', 1), ('exit', 1)] else ('errc', 3),
      ])
        (library: 'libc', name: name): arity,
    });
    final calls = target == Target.linuxX64
        ? compileFunction(fn, 'line', (d) => d.name)
        : arm.compileFunction(fn, 'line', (d) => d.name);
    calls.relocations.singleWhere((r) => r.kind.isCall && r.symbol == 'write');
    for (final n in [-0x8000000000000000, -17, 0, 42, 0x7fffffffffffffff]) {
      final m = _HeapTrace(target == Target.linuxX64 ? 1 : 4, linux);
      m.code[decimalLine] = fn;
      final requests = _lineTrace(m, n, linux);
      final digits = requests.first.$2
          .take(requests.first.$2.length - 1)
          .toList();
      final value = BigInt.from(n).toUnsigned(64);
      void check(List<(int, List<int>, int)> trace, bool ok) {
        final rows = [
          for (final (fd, bytes, sent) in trace) '⟨$fd, $bytes, $sent⟩',
        ];
        out.writeln(
          'example : lines.check $value $digits [${rows.join(', ')}] = $ok := by decide +kernel',
        );
      }

      check(requests, true);
      checked++;
      if (n == -17) {
        check(requests.skip(2).toList(), false);
        check([...requests]..[2] = requests[0], false);
        check([...requests]..last = (1, digits, digits.length), false);
        check([...requests]..[0] = (2, requests.first.$2, 0), false);
      }
    }
  }
  return checked;
}

List<(int, List<int>, int)> _lineTrace(_HeapTrace m, int n, bool linux) {
  const errno = 1 << 22;
  final requests = <(int, List<int>, int)>[];
  var errors = 0, polls = 0;
  m.system = (name, args) {
    switch (name) {
      case 'write':
        final [fd, address, length] = args;
        if (address < _HeapTrace.frame - 21 ||
            address + length > _HeapTrace.frame) {
          throw StateError('Line write outside the reserved 21 bytes.');
        }
        final bytes = [for (var i = 0; i < length; i++) m.load(address + i, 1)];
        final count = switch (requests.length) {
          0 || 2 => -1,
          1 => 1,
          _ => length,
        };
        requests.add((fd, bytes, max(0, count)));
        return count;
      case '__errno_location' || '__error':
        m.store(errno, errors++ == 0 ? 4 : (linux ? 11 : 35), 4);
        return errno;
      case 'poll':
        final [slot, length, timeout] = args;
        if (m.load(slot, 4) != 1 ||
            m.load(slot + 4, 2) != 4 ||
            length != 1 ||
            timeout != -1) {
          throw StateError('Wrong poll for stdout.');
        }
        polls++;
        return 1;
      default:
        throw StateError('Unexpected call to $name.');
    }
  };
  final result = m.call(decimalLine, [n]);
  if (errors != 2 || polls != 1 || result != 0) {
    throw StateError('Wrong write retries or return.');
  }
  return requests;
}
