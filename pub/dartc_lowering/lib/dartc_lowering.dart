import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';

extension MirLowering on MirFunction {
  /// This function in 64-bit machine words. A branch whose edges reach the
  /// same block selects each argument that differs, since both are computed.
  LirFunction lower() {
    var next = valueLimit;
    BasicBlock<WordOp> lowerBlock(BasicBlock<MirOp> block) {
      final definitions = [
        for (final (id, operation) in block.definitions)
          (
            id,
            switch (operation) {
              IntLiteral(:final value) => ConstI64(value),
              IntAdd(:final left, :final right) => AddI64(left, right),
              IntLess(:final left, :final right) => SignedLessI64(left, right),
              StaticCall(:final target, :final arguments) => CallI64(
                target,
                arguments,
              ),
            },
          ),
      ];
      var end = block.end;
      if (end case Branch(:final condition, :final yes, :final no)
          when yes.block == no.block) {
        final arguments = <int>[];
        for (final (i, ifTrue) in yes.arguments.indexed) {
          final ifFalse = no.arguments[i];
          if (ifTrue == ifFalse) {
            arguments.add(ifTrue);
          } else {
            definitions.add((next, SelectI64(condition, ifTrue, ifFalse)));
            arguments.add(next++);
          }
        }
        end = Jump(Edge(yes.block, arguments));
      }
      return BasicBlock(block.id, block.parameters, definitions, end);
    }

    return LirFunction(declaration, blocks.map(lowerBlock));
  }
}
