import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

const _b = BlockId.new, _v = ValueId.new;
const Declaration _body = Declaration(library: 'test', name: 'body');
const Declaration _maker = Declaration(library: 'test', name: 'maker');
const _tag = 7;

/// The body with [blocks] after splitting, and the function that makes an
/// activation of it from its own parameters.
({MirFunction body, MirFunction maker, List<int> references}) _split(
  List<BasicBlock<MirOp>> blocks, {
  Set<int> references = const {},
}) {
  final arguments = blocks.first.parameters.length - 1;
  final values = [for (var i = 0; i < arguments; i++) _v(i)];
  final layouts = <int, InstanceEdges>{};
  final maker = MirFunction(_maker, [
    BasicBlock(_b(0), values, [
      (_v(9), Activate(_body, values, _tag)),
    ], Return(_v(9))),
  ], signature: CallSignature(references: references, returnsReference: true));
  final suspensions = Suspensions([maker], layouts, keepsLines: false);
  final body = suspensions.split(
    MirFunction(
      _body,
      blocks,
      signature: CallSignature(references: {...references, arguments}),
    ),
  );
  return (
    body: body,
    maker: suspensions.expand(maker),
    references: layouts[_tag]!.strong,
  );
}

Iterable<O> _all<O>(MirFunction f) =>
    f.blocks.expand((b) => b.definitions).map((d) => d.$2).whereType<O>();

void main() {
  test('a loop keeps what changes and stores each argument once', () {
    // for (i = 0; i < n; i++) suspend(i)
    final (:body, :maker, :references) = _split([
      BasicBlock(
        _b(0),
        [_v(0), _v(1)],
        [(_v(2), IntLiteral(0)), (_v(3), IntLiteral(1))],
        Jump(Edge(_b(1), [_v(2)])),
      ),
      BasicBlock(
        _b(1),
        [_v(4)],
        [(_v(5), IntLess(_v(4), _v(0)))],
        Branch(_v(5), Edge(_b(2)), Edge(_b(3))),
      ),
      BasicBlock(_b(2), [], [
        (_v(6), Suspend(_v(4))),
        (_v(7), IntAdd(_v(4), _v(3))),
      ], Jump(Edge(_b(1), [_v(7)]))),
      BasicBlock(_b(3), [], [], Return(_v(2))),
    ]);
    expect(_all<Suspend>(body), isEmpty);
    // The counter and where to go on. The code, the state and the bound are
    // stored when the activation is made.
    expect(_all<WriteField>(body), hasLength(2));
    expect(_all<WriteField>(maker), hasLength(3));
    expect(_all<NewInstance>(maker).single.fields, 4);
    expect(references, isEmpty);
  });

  test('a value that a suspension left in its field is not stored again', () {
    final (:body, maker: _, :references) = _split(
      references: {0},
      [
        BasicBlock(
          _b(0),
          [_v(0), _v(1)],
          [
            (_v(2), ReadField(_v(0), 0, reference: true)),
            (_v(3), Suspend(_v(1))),
            (_v(4), Suspend(_v(3))),
            (_v(5), WriteField(_v(2), 0, _v(4), reference: true)),
          ],
          Return(_v(2)),
        ),
      ],
    );
    final stored = _all<WriteField>(body).where((op) => op.reference);
    expect(stored, hasLength(2));
    // The argument is not needed after the first part, so its field is free.
    expect(references, hasLength(1));
  });

  test('a body with one resumer keeps nothing for it', _oneResumer);

  test('a body that never suspends starts anew each time', () {
    final (:body, :maker, :references) = _split([
      BasicBlock(
        _b(0),
        [_v(0), _v(1)],
        [(_v(2), IntAdd(_v(0), _v(0)))],
        Return(_v(2)),
      ),
    ]);
    expect(_all<WriteField>(body), isEmpty);
    expect(_all<WriteField>(maker), hasLength(2));
    expect(references, isEmpty);
  });

  test(
    'non-reference passed value is excluded from signature and layout',
    _rawPassedValue,
  );
  test('per-body passedLane override handles word and floating', _laneOverride);
  test(
    'non-reference passedLane preserves zero-param and trailing ref params',
    _passedLaneEdgeCases,
  );
}

void _rawPassedValue() {
  final layouts = <int, InstanceEdges>{};
  final maker = MirFunction(_maker, [
    BasicBlock(
      _b(0),
      [_v(0)],
      [
        (_v(9), Activate(_body, [_v(0)], _tag)),
      ],
      Return(_v(9)),
    ),
  ], signature: const CallSignature(references: {0}, returnsReference: true));
  final suspensions = Suspensions(
    [maker],
    layouts,
    keepsLines: false,
    passedLane: .word,
  );
  final rawBody = MirFunction(_body, [
    BasicBlock(
      _b(0),
      [_v(0), _v(1)],
      [
        (_v(2), ReadField(_v(0), 0, reference: false)),
        (_v(3), Suspend(_v(2))),
        (_v(4), Suspend(_v(3))),
        (_v(5), IntAdd(_v(3), _v(4))),
        (_v(6), WriteField(_v(0), 0, _v(5), reference: false)),
      ],
      Return(_v(5)),
    ),
  ], signature: const CallSignature(references: {0}));

  final resumed = suspensions.split(rawBody);
  final expanded = suspensions.expand(maker);

  expect(resumed.signature.references, {0});
  expect(resumed.signature.doubles, isEmpty);
  expect(resumed.signature.returnsReference, isFalse);

  final info = suspensions.activationOf(_body)!;
  expect(info.target, _body);
  expect(info.classTag, _tag);
  expect(info.passedLane, Lane.word);
  expect(info.fields, _all<NewInstance>(expanded).single.fields);
  expect(info.edges.strong, layouts[_tag]!.strong);
  expect(info.layout.fields, info.fields);
  expect(info.layout.references, info.edges.strong);
  expect(suspensions.tagOf(_body), _tag);
  expect(suspensions.activations, contains(_body));

  // Only the reference argument _v(0) is traced; saved _v(3) must not be.
  expect(layouts[_tag]!.strong, hasLength(1));
  expect(_all<WriteField>(resumed).where((op) => op.reference), isEmpty);
}

void _laneOverride() {
  for (final lane in [Lane.word, Lane.floating]) {
    final layouts = <int, InstanceEdges>{};
    final maker = MirFunction(_maker, [
      BasicBlock(
        _b(0),
        [_v(0)],
        [
          (_v(9), Activate(_body, [_v(0)], _tag)),
        ],
        Return(_v(9)),
      ),
    ], signature: const CallSignature(returnsReference: true));
    final suspensions = Suspensions([maker], layouts, keepsLines: false);
    final resumed = suspensions.split(
      MirFunction(_body, [
        BasicBlock(
          _b(0),
          [_v(0), _v(1)],
          [(_v(2), Suspend(_v(0))), (_v(3), IntAdd(_v(0), _v(2)))],
          Return(_v(3)),
        ),
      ]),
      passedLane: lane,
    );
    expect(resumed.signature.references, {0});
    expect(resumed.signature.doubles, lane == .floating ? {1} : isEmpty);
    final info = suspensions.activationOf(_body)!;
    expect(info.passedLane, lane);
    expect(info.edges.strong, isEmpty);
  }
}

void _passedLaneEdgeCases() {
  // Zero activation arguments (only the trailing resumer parameter).
  final zeroLayouts = <int, InstanceEdges>{};
  final zeroMaker = MirFunction(_maker, [
    BasicBlock(_b(0), const [], [
      (_v(0), Activate(_body, const [], _tag)),
    ], Return(_v(0))),
  ], signature: const CallSignature(returnsReference: true));
  final zeroSusp = Suspensions(
    [zeroMaker],
    zeroLayouts,
    keepsLines: false,
    passedLane: .word,
  );
  final zeroResumed = zeroSusp.split(
    MirFunction(_body, [
      BasicBlock(
        _b(0),
        [_v(0)],
        [(_v(1), IntLiteral(1)), (_v(2), Suspend(_v(1)))],
        Return(_v(2)),
      ),
    ]),
  );
  expect(zeroResumed.signature.references, {0});
  expect(zeroLayouts[_tag]!.strong, isEmpty);

  // Reference activation argument stays traced when trailing resumer is raw.
  final refLayouts = <int, InstanceEdges>{};
  final refMaker = MirFunction(_maker, [
    BasicBlock(
      _b(0),
      [_v(0)],
      [
        (_v(1), Activate(_body, [_v(0)], _tag)),
      ],
      Return(_v(1)),
    ),
  ], signature: const CallSignature(references: {0}, returnsReference: true));
  final refSusp = Suspensions(
    [refMaker],
    refLayouts,
    keepsLines: false,
    passedLane: .word,
  );
  refSusp.split(
    MirFunction(_body, [
      BasicBlock(
        _b(0),
        [_v(0), _v(1)],
        [
          (_v(2), IntLiteral(1)),
          (_v(3), Suspend(_v(2))),
          (_v(4), ReadField(_v(0), 0, reference: false)),
          (_v(5), IntAdd(_v(3), _v(4))),
        ],
        Return(_v(5)),
      ),
    ], signature: const CallSignature(references: {0})),
  );
  expect(refLayouts[_tag]!.strong, hasLength(1));
}

void _oneResumer() {
  for (final toOne in [false, true]) {
    final (:body, maker: _, :references) = _split([
      BasicBlock(
        _b(0),
        [_v(0), _v(1)],
        [
          (_v(2), Suspend(_v(0), toOne: toOne)),
          (_v(3), WriteField(_v(1), 0, _v(0), reference: false)),
        ],
        Return(_v(0)),
      ),
    ]);
    expect(references, hasLength(toOne ? 0 : 1));
    final written = _all<WriteField>(body)
        .firstWhere((write) => write.field == 0)
        .receiver;
    final passed = body.blocks.first.parameters.last;
    expect(written == passed, toOne);
  }
}
