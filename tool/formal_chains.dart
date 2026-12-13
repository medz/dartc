part of 'formal.dart';

/// The index is the only parameter. The step writes the recursive call's
/// result into one reference field and writes scalars everywhere else.
MirFunction _building(int tag, int link, List<int> fields) {
  const signature = CallSignature(returnsReference: true);
  ValueId v(int i) => ValueId(i);
  final scalars = [v(0), v(1), v(4)];
  return MirFunction(_self, signature: signature, [
    BasicBlock(
      BlockId(0),
      [v(0)],
      [(v(1), IntLiteral(0)), (v(2), WordEquals(v(0), v(1)))],
      Branch(v(2), Edge(BlockId(1)), Edge(BlockId(2))),
    ),
    BasicBlock(BlockId(1), [], [(v(3), NullLiteral())], Return(v(3))),
    BasicBlock(BlockId(2), [], [
      (v(4), IntLiteral(1)),
      (v(5), IntSubtract(v(0), v(4))),
      (v(6), StaticCall(_self, [v(5)], signature: signature)),
      (v(7), NewInstance(tag, fields.length, storage: .heap)),
      for (final (i, selector) in fields.indexed)
        (
          v(8 + i),
          WriteField(
            v(7),
            i,
            i == link ? v(6) : scalars[selector],
            reference: i == link,
          ),
        ),
    ], Return(v(7))),
  ]);
}

String _chainOp(MirOp op) => switch (op) {
  IntLiteral(:final value) => '(.lit $value)',
  WordEquals(:final left, :final right) =>
    '(.other 0 [${left.index}, ${right.index}])',
  IntSubtract(:final left, :final right) =>
    '(.other 1 [${left.index}, ${right.index}])',
  NullLiteral() => '(.other 5 [])',
  StaticCall(
    target: _self,
    :final arguments,
    signature: CallSignature(returnsReference: true),
  ) =>
    '(.call ${_values(arguments)})',
  NewInstance(:final classTag, :final fields, storage: .heap) =>
    '(.other 2 [$classTag, $fields])',
  WriteField(:final receiver, :final field, :final value, :final reference) =>
    reference
        ? '(.write ${receiver.index} $field ${value.index})'
        : '(.other 3 [${receiver.index}, $field, ${value.index}])',
  NewChain(:final length, :final classTag, :final link, :final values) =>
    '(.other 4 ${[length.index, classTag, link, for (final v in values) v == null ? 0 : v + 1]})',
  _ => throw StateError('Unexpected construction $op'),
};

int _chains(List<String> lines) {
  const signatures = {_self: 1, allocateObject: 2};
  final random = Random(285);
  var checked = 0;
  for (final width in [1, 2, 3, 4, 7]) {
    for (final link in {0, width - 1}) {
      final tag = 1 + random.nextInt(100);
      final fields = [
        for (var i = 0; i < width; i++) i == link ? 1 : random.nextInt(3),
      ];
      final body = _building(tag, link, fields);
      final loop = constructInLoops(body);
      verifyMir(body, .frontend, signatures);
      verifyMir(loop, .functionOptimization, signatures);
      final checker =
          'chains.accepts ${_leanBlocks(body, _chainOp)} '
          '${_leanBlocks(loop, _chainOp)} ⟨$tag, $link, $fields⟩ '
          '${_HeapTrace.arena}';
      for (final single in [true, false]) {
        final code = loop.lower(everyAllocation: single);
        verifyLir(code, signatures);
        for (final n in [0, 1, 2, 5, 8]) {
          final m = _HeapTrace(4, false)..grants.clear();
          m.code[_self] = code;
          final result = m.call(_self, [n]);
          final bytes = 8 * (width + 1);
          final rows = [
            for (var i = n - 1; i >= 0; i--)
              for (final at in [_HeapTrace.arena + i * bytes])
                [for (var j = 0; j < bytes; j += 8) m.load(at + j)],
          ];
          final sizes = single ? List.filled(n, 1) : [if (n > 0) n];
          lines.add(
            'example : $checker $n $sizes ⟨${m.grants}, $result, $rows⟩ '
            '= true := by decide +kernel',
          );
          if (!single && n == 5) {
            rows.first[link + 1] = 0;
            lines.add(
              'example : $checker $n $sizes ⟨${m.grants}, $result, $rows⟩ '
              '= false := by decide +kernel',
            );
          }
          checked++;
        }
      }
    }
  }
  return checked;
}
