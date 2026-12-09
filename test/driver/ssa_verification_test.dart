import 'package:dartc_compiler/driver.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/verify.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

const _declaration = (library: 'file:///example.dart', name: 'choose');
const _entry = BlockId(0),
    _yes = BlockId(1),
    _no = BlockId(2),
    _join = BlockId(3);
const _condition = ValueId(0),
    _left = ValueId(1),
    _right = ValueId(2),
    _result = ValueId(3);

const _rerun =
    'DARTC_VERIFY_SSA=1 dart test test/driver/ssa_verification_test.dart';

Matcher _failure(SsaPhase phase, BlockId block, ValueId value, String reason) =>
    throwsA(
      isA<SsaVerificationError>()
          .having((error) => error.phase, 'phase', phase)
          .having((error) => error.declaration, 'declaration', _declaration)
          .having((error) => error.block, 'block', block)
          .having((error) => error.value, 'value', value)
          .having((error) => error.reason, 'reason', contains(reason)),
    );

void main() {
  test('SSA reports invalid definitions, uses and edges at their phase', () {
    final mirEntry = BasicBlock<MirOp>(
      _entry,
      [_condition],
      [],
      Branch(_condition, Edge(_yes), Edge(_no)),
    );
    final mirYes = BasicBlock<MirOp>(_yes, [], [
      (_left, IntLiteral(4)),
    ], Jump(Edge(_join, [_left])));
    final mirNo = BasicBlock<MirOp>(_no, [], [
      (_right, IntLiteral(9)),
    ], Jump(Edge(_join, [_right])));
    final mirJoin = BasicBlock<MirOp>(_join, [_result], [], Return(_result));
    final duplicate = BasicBlock<MirOp>(_no, [], [
      (_left, IntLiteral(9)),
    ], Jump(Edge(_join, [_left])));
    final nonDominating = BasicBlock<MirOp>(
      _join,
      [_result],
      [],
      Return(_left),
    );

    expect(
      () => verifyMir(
        MirFunction(_declaration, [mirEntry, mirYes, duplicate, mirJoin]),
        .frontend,
        {},
      ),
      _failure(.frontend, _no, _left, 'defined more than once'),
      reason: _rerun,
    );
    expect(
      () => verifyMir(
        MirFunction(_declaration, [mirEntry, mirYes, mirNo, nonDominating]),
        .functionOptimization,
        {},
      ),
      _failure(.functionOptimization, _join, _left, 'does not dominate'),
      reason: _rerun,
    );

    final lir = LirFunction(_declaration, [
      BasicBlock(_entry, [_condition], [], Jump(Edge(_join))),
      BasicBlock(_join, [_result], [], Return(_result)),
    ]);
    expect(
      () => verifyLir(lir, {}),
      _failure(.lowering, _entry, _result, 'passes 0 arguments, expected 1'),
      reason: _rerun,
    );
  });

  for (final host in Host.all.where((host) => host.target == .macosArm64)) {
    test('verifying SSA preserves pure and mixed executable bytes', () async {
      final source = writeSources({
        'mixed.dart': '''
int twice(int x) => x + x;
void main(List<String> args) {
  print(twice(args.length));
  print(args[0]);
}
''',
      });
      final options = CompileOptions(
        target: host.target,
        experimentalSsa: true,
      );
      final sdk = await packagedSdkFor(options);
      for (final (path, backend) in [
        ('test/driver/linked_step.dart', ExecutableBackend.ssa),
        ('${source.path}/mixed.dart', ExecutableBackend.mixed),
      ]) {
        final baseline = await buildExecutable(
          path,
          sdk,
          options,
          verifiesSsa: false,
        );
        final verified = await buildExecutable(
          path,
          sdk,
          options,
          verifiesSsa: true,
        );
        expect(
          (baseline.backend, verified.backend),
          (backend, backend),
          reason: _rerun,
        );
        expect(verified.bytes, baseline.bytes, reason: _rerun);
      }
    });
  }
}
