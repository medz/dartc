import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/optimize.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';

String _program(String update) =>
    '''
import 'dart:isolate';

class WriteCommand {
  String path;
  WriteCommand(this.path);

  Future<void> execute() async {
    await Future<void>.value();
    final name = path.toLowerCase();
    if (name.endsWith('.json')) {
      print('selected encoder: json');
    } else {
      print('selected encoder: text');
    }
  }
}

Future<void> main(List<String> args) async {
  final command = WriteCommand('data.json');
  $update
  await Isolate.run(command.execute);
}
''';

void main() {
  test(
    'entry literals follow each function and preserve external arguments',
    () {
      final entry = HirBlock(const [.boolean]);
      final yes = HirBlock(), no = HirBlock();
      entry.end(HirBranch(entry.parameters.single, HirEdge(yes), HirEdge(no)));
      yes.end(HirReturn(yes.add(HirConst(3))));
      no.end(HirReturn(no.add(HirConst(2))));

      HirFunction choice(String name) =>
          HirFunction(name, const [.boolean], .integer)
            ..define([entry, yes, no]);

      final knownFalse = choice('knownFalse'), knownTrue = choice('knownTrue');
      final external = choice('external');
      final code = HirBlock();
      final off = code.add(HirConst(false)), on = code.add(HirConst(true));
      final left = code.add(HirCall(knownFalse, [off]));
      final right = code.add(HirCall(knownTrue, [on]));
      final other = code.add(HirCall(external, [on]));
      final subtotal = code.add(HirIntBinary(.add, left, right));
      code.end(HirExit(code.add(HirIntBinary(.add, subtotal, other))));
      final main = HirFunction('main', const [])..define([code]);
      final module = HirModule(main, [main, knownFalse, knownTrue, external]);
      verifyHir(module);
      expect(HirInterpreter(module).run(), 8);

      final optimized = optimizeProgram(
        module,
        additionalRoots: [external],
        enabled: const {Optimization.devirtualize},
      );
      verifyHir(optimized);
      expect(HirInterpreter(optimized).run(), 8);
      expect(
        knownFalse.blocks.any((block) => block.terminator is HirBranch),
        isFalse,
      );
      expect(
        knownTrue.blocks.any((block) => block.terminator is HirBranch),
        isFalse,
      );
      expect(
        external.blocks.any((block) => block.terminator is HirBranch),
        isTrue,
      );
    },
  );

  test(
    'prunes a suffix branch through a copied command and async frame',
    () async {
      for (final (update, expected) in [
        ('', {'selected encoder: json'}),
        (
          'if (args.isNotEmpty) command.path = args.single;',
          {'selected encoder: json', 'selected encoder: text'},
        ),
      ]) {
        final module = optimizeProgram(await translate(_program(update)));
        verifyHir(module);
        final outputs = <String>{};
        for (final function in module.functions) {
          for (final block in function.blocks) {
            for (final instruction in block.instructions) {
              if (instruction case HirStatic(:final object)
                  when object.target.stringEncoding ==
                      HirStringEncoding.latin1) {
                final text = String.fromCharCodes(object.elements!.cast<int>());
                if (text.startsWith('selected encoder:')) outputs.add(text);
              }
            }
          }
        }
        expect(outputs, expected);
      }
    },
  );
}
