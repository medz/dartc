import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart';

const _entry = Declaration(library: 'test', name: 'entry');
const _pass = Declaration(library: 'test', name: 'pass');
const _use = Declaration(library: 'test', name: 'use');
const _read = Declaration(library: 'test', name: 'read');
const _show = Declaration(library: 'test', name: 'show');
const _v = ValueId.new, _b = BlockId.new;

void main() {
  test('what calls stop passing keeps its effects and the other lanes', () {
    const signature = CallSignature(references: {2}, doubles: {3});
    final all = [for (var i = 0; i < 4; i++) _v(i)];
    final use = MirFunction(_use, [
      BasicBlock(_b(0), all, [
        (_v(4), StaticCall(_show, all.skip(1))),
      ], Return(_v(4))),
    ], signature: signature);
    final pass = MirFunction(_pass, [
      BasicBlock(_b(0), all, [
        (_v(5), IntAdd(_v(0), _v(1))),
        (
          _v(4),
          StaticCall(_use, [_v(5), ...all.skip(1)], signature: signature),
        ),
      ], Return(_v(4))),
    ], signature: signature);
    final entry = MirFunction(_entry, [
      BasicBlock(_b(0), all.skip(2), [
        (_v(0), StaticCall(_read, [])),
        (_v(1), IntLiteral(7)),
        (_v(4), StaticCall(_pass, all, signature: signature)),
      ], Return(_v(4))),
    ]);
    final bodies = {_entry: entry, _pass: pass, _use: use};
    LeafInliner(bodies, roots: {_entry}).trimArguments([
      [_use],
      [_pass],
      [_entry],
    ]);
    StaticCall last(Declaration id) =>
        bodies[id]!.blocks.single.definitions.last.$2 as StaticCall;
    expect(bodies[_entry]!.callees, contains(_read));
    expect(bodies[_pass]!.parameters, all.skip(2));
    expect(last(_entry).arguments, all.skip(2));
    expect(last(_entry).signature, bodies[_pass]!.signature);
    expect(
      last(_entry).signature,
      const CallSignature(references: {0}, doubles: {1}),
    );
    expect(bodies[_pass]!.operations[_v(1)], isA<IntLiteral>());
    expect(last(_pass).arguments, all.skip(1));
    expect(last(_pass).signature, bodies[_use]!.signature);
  });

  test('entries and functions taken as values keep their parameters', () {
    MirFunction fixed(Declaration id) => MirFunction(id, [
      BasicBlock(_b(0), [_v(0)], [(_v(1), IntLiteral(1))], Return(_v(1))),
    ]);
    final entry = MirFunction(_entry, [
      BasicBlock(_b(0), [], [
        (_v(0), FunctionReference(_pass)),
        (_v(1), StaticCall(_pass, [_v(0)])),
        (_v(2), StaticCall(_use, [_v(1)])),
      ], Return(_v(2))),
    ]);
    final bodies = {_entry: entry, _pass: fixed(_pass), _use: fixed(_use)};
    LeafInliner(bodies, roots: {_entry, _use}).trimArguments([
      [_pass, _use],
      [_entry],
    ]);
    expect(bodies[_pass]!.parameters, [_v(0)]);
    expect(bodies[_use]!.parameters, [_v(0)]);
  });
}
