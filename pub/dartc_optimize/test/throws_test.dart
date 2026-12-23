import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:test/test.dart' hide Throws;

const _quiet = Declaration(library: 'test', name: 'quiet');
const _loud = Declaration(library: 'test', name: 'loud');
const _quietTable = Declaration(library: 'test', name: 'table of quiet');
const _loudTable = Declaration(library: 'test', name: 'table of loud');
const _caller = Declaration(library: 'test', name: 'caller');
const _v = ValueId.new, _b = BlockId.new;

void main() {
  test('a handler stays where a function of the table can throw', () {
    expect(_catches(_quietTable, _loudTable), isFalse);
    expect(_catches(_loudTable, _quietTable), isTrue);
    expect(_catches(null, _quietTable), isFalse);
    expect(_catches(null, _loudTable), isTrue);
  });
}

/// Whether a call keeps its handler that enters what it selects from [called],
/// or any value if that is null. The program returns a function of [other].
bool _catches(Declaration? called, Declaration other) {
  MirFunction body(Declaration id, List<(ValueId, MirOp)> definitions) =>
      MirFunction(id, [
        BasicBlock(_b(0), [_v(0)], definitions, Return(_v(0))),
      ]);
  final settled = Throws({
    for (final body in [
      body(_quiet, const []),
      body(_loud, [
        (_v(1), StaticCall(throwObject, [_v(0)])),
      ]),
      body(_quietTable, [
        (_v(1), FunctionTable([3], [_quiet])),
      ]),
      body(_loudTable, [
        (_v(1), FunctionTable([5], [_loud])),
      ]),
      MirFunction(_caller, [
        BasicBlock(
          _b(0),
          [_v(0)],
          [
            (_v(1), SelectedFunction(_v(0), other)),
            if (called != null) (_v(2), SelectedFunction(_v(0), called)),
            (_v(3), Invoke(called == null ? _v(0) : _v(2), [_v(0)])),
          ],
          Catch(_v(3), Edge(_b(1)), Edge(_b(2))),
        ),
        for (final i in [1, 2]) BasicBlock(_b(i), [], [], Return(_v(1))),
      ]),
    ])
      body.declaration: body,
  }).settle(const {}, readsTraces: false);
  return settled[_caller]!.blocks.first.end is Catch;
}
