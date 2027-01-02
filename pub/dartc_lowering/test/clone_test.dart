import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:test/test.dart';

const _b = BlockId.new, _v = ValueId.new;
const _cloneFn = Declaration(library: 'test', name: 'clonePair');

void main() {
  test('CloneInstance packs, tracks reference, and lowers', _packsAndLowers);
  test('CloneInstance disables frame-only lowering', _disablesFrameOnly);
  test('CloneInstance clears unwritten NewInstance fields', _clearsUnwritten);
}

void _packsAndLowers() {
  final fn = MirFunction(_cloneFn, [
    BasicBlock(
      _b(0),
      [_v(0)],
      [(_v(1), CloneInstance(_v(0))), (_v(2), CloneInstance(_v(1)))],
      Return(_v(2)),
    ),
  ], signature: const CallSignature(references: {0}, returnsReference: true));

  expect(fn.references, containsAll([_v(0), _v(1), _v(2)]));
  final op = fn.blocks.single.definitions.first.$2;
  expect(
    op.effects.reads,
    containsAll([MemoryKind.fields, MemoryKind.elements, MemoryKind.bytes]),
  );
  expect(op.effects.collects, isTrue);

  final forms = PackedForms();
  final packed = forms.pack(fn);
  final opened = packed.open(forms.operations);
  expect(
    opened.blocks.single.definitions.map((d) => d.$2),
    everyElement(isA<CloneInstance>()),
  );
  expect(forms.operations, hasLength(1));

  final lowered = fn.lower(
    heapCalls: (collecting: {_cloneFn}, retainingNothing: {}),
  );
  final calls = lowered.blocks
      .expand((b) => b.definitions)
      .map((d) => d.$2)
      .whereType<CallDirect>()
      .toList();
  expect(calls, hasLength(2));
  for (final call in calls) {
    expect(call.target, cloneObject);
    expect(call.collects, isTrue);
    expect(call.signature.references, {0});
    expect(call.signature.returnsReference, isTrue);
  }
}

void _disablesFrameOnly() {
  final fn = MirFunction(_cloneFn, [
    BasicBlock(_b(0), [_v(0)], [(_v(1), CloneInstance(_v(0)))], Return(_v(1))),
  ], signature: const CallSignature(references: {0}, returnsReference: true));
  final plan = CallInputs(
    {_cloneFn: fn},
    [_cloneFn],
    closed: (collecting: {_cloneFn}, retainingNothing: {}),
    frameBytes: 1024,
  ).finish();
  expect(plan.frameOnly, isFalse);
}

void _clearsUnwritten() {
  final fn = MirFunction(_cloneFn, [
    BasicBlock(
      _b(0),
      [_v(0)],
      [
        (_v(1), NewInstance(7, 2, storage: .heap)),
        (_v(2), CloneInstance(_v(1))),
      ],
      Return(_v(2)),
    ),
  ], signature: const CallSignature(references: {0}, returnsReference: true));
  final lowered = fn.lower(
    heapCalls: (collecting: {_cloneFn}, retainingNothing: {}),
  );
  final ops = lowered.blocks.expand((b) => b.definitions).map((d) => d.$2);
  expect(ops.whereType<InitializeWord>(), hasLength(2));
  final firstClone = ops.whereType<CallDirect>().singleWhere(
    (c) => c.target == cloneObject,
  );
  expect(firstClone.arguments, [_v(1)]);
}
