import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:test/test.dart';

const _b = BlockId.new, _v = ValueId.new;
const _callee = Declaration(library: 'test', name: 'callee');

MirFunction _call(SourceLine? line) => MirFunction(_callee, [
  BasicBlock(_b(0), const [], [
    (_v(0), StaticCall(_callee, const [], line: line)),
  ], Return(_v(0))),
]);

void main() {
  test('a packed function opens as it was', () {
    final forms = PackedForms(), body = _body();
    final packed = forms.pack(body);
    // Another function shares what operations do and not what they read.
    final other = forms.pack(_body(from: 1000));
    final opened = packed.open(forms.operations);
    expect(_text(opened), _text(body));
    expect(_text(other.open(forms.operations)), _text(_body(from: 1000)));
    expect(opened.signature, body.signature);
    expect(packed.declaration, body.declaration);
  });

  test('a packed function with lines is another than one without', () {
    final forms = PackedForms();
    final plain = forms.pack(_call(null));
    final lined = forms.pack(_call(const SourceLine(1)));
    expect(plain.isSame(lined), isFalse);
    expect(lined.isSame(plain), isFalse);
  });

  test('a packed function opens with what replaces its operations', () {
    final forms = PackedForms();
    final packed = forms.pack(
      MirFunction(_callee, [
        BasicBlock(_b(0), const [], [
          (_v(0), IntLiteral(3)),
          (_v(1), StaticCall(_callee, [_v(0)])),
        ], Return(_v(1))),
      ]),
    );
    forms.replace((op) => op is IntLiteral ? IntLiteral(op.value + 1) : op);
    final [(_, number), (_, call)] = packed
        .open(forms.operations)
        .blocks
        .single
        .definitions;
    expect((number as IntLiteral).value, 4);
    expect(call.inputs, [_v(0)]);
  });

  test('operations that differ only in what few phases read stay apart', () {
    final reads = [
      ClassTag(_v(0)),
      ClassTag(_v(0), usual: 7),
      StaticCall(_callee, [_v(0)]),
      StaticCall(_callee, [_v(0)], fails: true),
      StaticCall(_callee, [_v(0)], classTag: 9),
      ConstructRecord([_v(0)]),
      ConstructRecord([_v(0), _v(0)]),
      ReadField(_v(0), 0, reference: true),
      ReadField(_v(0), 0, reference: true, weak: true),
      WriteField(_v(0), 0, _v(0), reference: true),
      WriteField(_v(0), 0, _v(0), reference: true, memo: true),
      ReadField(_v(0), 0, reference: true),
    ];
    final forms = PackedForms();
    final packed = forms.pack(
      MirFunction(_callee, [
        BasicBlock(
          _b(0),
          [_v(0)],
          [for (final (i, op) in reads.indexed) (_v(i + 1), op)],
          Return(_v(0)),
        ),
      ]),
    );
    final opened = packed.open(forms.operations);
    final ops = [for (final (_, op) in opened.blocks.single.definitions) op];
    expect((ops[0] as ClassTag).usual, null);
    expect((ops[1] as ClassTag).usual, 7);
    expect(() => ops[0].inputs[0] = _v(1), throwsUnsupportedError);
    expect((ops[2] as StaticCall).fails, false);
    expect((ops[3] as StaticCall).fails, true);
    expect((ops[4] as StaticCall).classTag, 9);
    expect(ops.map((op) => op.form), reads.map((op) => op.form));
    expect(forms.operations, hasLength(reads.length - 1));
  });
}

/// A function with every way to end a block, whose values count [from] a number.
MirFunction _body({int from = 0}) {
  ValueId v(int i) => _v(from + i);
  return MirFunction(
    Declaration(library: 'test', name: 'body'),
    signature: CallSignature(references: {1}, returnsReference: true),
    [
      BasicBlock(
        _b(0),
        [v(0), v(1)],
        [(v(2), IntLiteral(-1)), (v(3), IntAdd(v(0), v(2)))],
        Branch(v(3), Edge(_b(9), [v(1), v(0)]), Edge(_b(4))),
      ),
      BasicBlock(
        _b(9),
        [v(300), v(5)],
        [
          (v(6), StaticCall(_callee, [v(300)])),
        ],
        Catch(v(6), Edge(_b(5)), Edge(_b(6))),
        cold: true,
      ),
      BasicBlock(_b(4), [], [], Jump(Edge(_b(5)))),
      BasicBlock(_b(5), [], [(v(7), NullLiteral())], Return(v(7), [v(0)])),
      BasicBlock(_b(6), [], [
        (v(8), StaticCall(_callee, [v(1)], fails: true)),
      ], Stop(v(8), frame: .left)),
      BasicBlock(_b(7), [], [], Unreachable()),
    ],
  );
}

String _text(MirFunction body) => [
  for (final b in body.blocks) ...[
    '${b.id} ${b.parameters} ${b.cold}',
    for (final (id, op) in b.definitions) '  $id ${op.form} ${op.inputs}',
    switch (b.end) {
      Stop(:final call, :final frame) => '  stop $call $frame',
      final end =>
        '  ${end.runtimeType} ${end.inputs} '
            '${[for (final e in end.edges) (e.block, e.arguments)]}',
    },
  ],
].join('\n');
