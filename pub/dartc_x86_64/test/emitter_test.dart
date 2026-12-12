import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

void main() {
  test(
    'a widened jump moves the collecting call and its root map together',
    () {
      const fn = (library: 'test', name: 'f');
      const collect = (library: 'test', name: 'collect');
      final builder = WordBuilder(fn);
      final start = builder.block(2),
          work = builder.block(),
          done = builder.block();
      final [root, condition] = start.parameters;
      start.end = Branch(condition, done.edge(), work.edge());
      for (var i = 0; i < 32; i++) {
        work.add(StoreWord(root, condition, .word, 8 * i));
      }
      work.add(CallDirect(collect, const [], collects: true));
      work.end = Jump(done.edge());
      done.end = Return(root);

      final code = compileFunction(
        builder.finish(
          signature: const CallSignature(
            references: {0},
            returnsReference: true,
          ),
        ),
        fn.name,
        (d) => d.name,
      );
      final call = code.relocations.single, point = code.safepoints.single;
      expect(call.symbol, collect.name);
      expect(point.offset, call.offset + 4);
      expect(code.code[call.offset - 1], 0xe8);
      expect(point.slots, [8]);
    },
  );
}
