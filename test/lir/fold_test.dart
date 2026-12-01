import 'package:dartc_compiler/lir.dart';
import 'package:test/test.dart';

enum _Between() { nothing, store, call, allocate }

void main() {
  test('a repeated load is valid only for the same available memory', () {
    for (final between in _Between.values) {
      for (final private in [false, true]) {
        for (final fold in [false, true]) {
          final entry = LirBlock(), middle = LirBlock(), exit = LirBlock();
          final bad = LirBlock()..end(Unreachable());
          final address = entry.add(SymbolAddress('cell'));
          final first = entry.add(Load(.i64, address));
          final bit = entry.add(ConstInt(1));
          entry.end(
            Branch(
              entry.add(IntBinary(.xor, bit, bit)),
              LirEdge(bad),
              LirEdge(middle),
            ),
          );
          final before = middle.add(SymbolAddress('cell'));
          final signature = LirSignature([.ptr]);
          switch (between) {
            case .nothing:
              break;
            case .store:
              middle.add(Store(.i64, before, middle.add(ConstInt(42))));
            case .call:
              middle.add(Call('change', signature, [before]));
            case .allocate:
              middle.add(Alloc(middle.add(ConstInt(32))));
          }
          middle.end(Jump(LirEdge(exit)));
          final last = exit.add(Load(.i64, exit.add(SymbolAddress('cell'))));
          exit.end(Return(exit.add(IntBinary(.sub, last, first))));
          final f = LirFunction('f', LirSignature([], .i64), [
            entry,
            middle,
            exit,
            bad,
          ]);
          final body = fold ? foldFunction(f, {if (private) 'cell'}) : f;
          final module = LirModule(
            functions: [body],
            data: [
              LirData(
                'cell',
                [5, 0, 0, 0, 0, 0, 0, 0],
                writable: true,
                isolated: private,
              ),
            ],
            externals: [LirExternal('change', signature)],
          );
          verifyModule(module);
          final result = LirInterpreter(
            module,
            externals: {
              'change': (memory, args) {
                memory.store(.i64, args.single, 0, 17);
                return null;
              },
            },
          ).call('f', []);
          expect(result, switch (between) {
            .call => 12,
            .store => 37,
            _ => 0,
          });
          if (!fold) continue;
          expect(body.blocks.contains(bad), isFalse);
          expect(
            body.blocks.expand((b) => b.instructions).whereType<Load>(),
            hasLength(private && between == .nothing ? 1 : 2),
          );
        }
      }
    }
  });
}
