import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _b = BlockId.new, _v = ValueId.new;
const _fn = Declaration(library: 'test', name: 'cloneAroundWrites');

void main() {
  test(
    'optimize keeps CloneInstance around field writes and never CSEs',
    _aroundWrites,
  );
  test('optimize does not eliminate unused CloneInstance', _keepsUnused);
  test('optimize keeps WriteField before CloneInstance in a loop', _inLoop);
}

void _aroundWrites() {
  final fn = MirFunction(_fn, [
    BasicBlock(
      _b(0),
      [_v(0)],
      [
        (_v(1), IntLiteral(1)),
        (_v(2), IntLiteral(2)),
        (_v(3), WriteField(_v(0), 0, _v(1))),
        (_v(4), CloneInstance(_v(0))),
        (_v(5), WriteField(_v(0), 0, _v(2))),
        (_v(6), CloneInstance(_v(0))),
        (_v(7), ReadField(_v(4), 0)),
        (_v(8), ReadField(_v(6), 0)),
        (_v(9), IntAdd(_v(7), _v(8))),
      ],
      Return(_v(9)),
    ),
  ], signature: const CallSignature(references: {0}));

  final ops = fn
      .optimize()
      .blocks
      .expand((b) => b.definitions)
      .map((d) => d.$2)
      .toList();
  expect(ops.whereType<CloneInstance>(), hasLength(2));
  final firstWrite = ops.indexWhere(
    (op) => op is WriteField && op.value == _v(1),
  );
  final firstClone = ops.indexWhere((op) => op is CloneInstance);
  final secondWrite = ops.indexWhere(
    (op) => op is WriteField && op.value == _v(2),
  );
  final secondClone = ops.lastIndexWhere((op) => op is CloneInstance);
  expect(firstWrite, greaterThanOrEqualTo(0));
  expect(firstClone, greaterThan(firstWrite));
  expect(secondWrite, greaterThan(firstClone));
  expect(secondClone, greaterThan(secondWrite));
}

void _keepsUnused() {
  final fn = MirFunction(_fn, [
    BasicBlock(_b(0), [_v(0)], [(_v(1), CloneInstance(_v(0)))], Return(_v(0))),
  ], signature: const CallSignature(references: {0}, returnsReference: true));
  final clones = fn
      .optimize()
      .blocks
      .expand((b) => b.definitions)
      .map((d) => d.$2)
      .whereType<CloneInstance>();
  expect(clones, hasLength(1));
}

void _inLoop() {
  final fn = MirFunction(_fn, [
    BasicBlock(
      _b(0),
      [_v(0), _v(1)],
      [(_v(2), IntLiteral(0)), (_v(3), IntLiteral(1))],
      Jump(Edge(_b(1), [_v(2)])),
    ),
    BasicBlock(
      _b(1),
      [_v(4)],
      [(_v(5), IntLess(_v(4), _v(1)))],
      Branch(_v(5), Edge(_b(2)), Edge(_b(3))),
    ),
    BasicBlock(_b(2), [], [
      (_v(6), WriteField(_v(0), 0, _v(4))),
      (_v(7), CloneInstance(_v(0))),
      (_v(8), IntAdd(_v(4), _v(3))),
    ], Jump(Edge(_b(1), [_v(8)]))),
    BasicBlock(_b(3), [], [], Return(_v(4))),
  ], signature: const CallSignature(references: {0}));
  final body = fn.optimize().blocks.firstWhere(
    (b) => b.definitions.any((d) => d.$2 is CloneInstance),
  );
  final writeAt = body.definitions.indexWhere((d) => d.$2 is WriteField);
  final cloneAt = body.definitions.indexWhere((d) => d.$2 is CloneInstance);
  expect(writeAt, greaterThanOrEqualTo(0));
  expect(cloneAt, greaterThan(writeAt));
}
