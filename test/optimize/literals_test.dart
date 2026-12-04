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
  test('entry literals follow each function and preserve mixed arguments', () {
    final entry = HirBlock(const [.boolean]);
    final yes = HirBlock(), no = HirBlock();
    entry.end(HirBranch(entry.parameters.single, HirEdge(yes), HirEdge(no)));
    yes.end(HirReturn(yes.add(HirConst(3))));
    no.end(HirReturn(no.add(HirConst(2))));

    HirFunction choice(String name) =>
        HirFunction(name, const [.boolean], .integer)..define([entry, yes, no]);

    final knownFalse = choice('knownFalse'), knownTrue = choice('knownTrue');
    final mixed = choice('mixed');
    final code = HirBlock();
    final off = code.add(HirConst(false)), on = code.add(HirConst(true));
    final left = code.add(HirCall(knownFalse, [off]));
    final right = code.add(HirCall(knownTrue, [on]));
    final eitherOn = code.add(HirCall(mixed, [on]));
    final eitherOff = code.add(HirCall(mixed, [off]));
    final subtotal = code.add(HirIntBinary(.add, left, right));
    final either = code.add(HirIntBinary(.add, eitherOn, eitherOff));
    code.end(HirExit(code.add(HirIntBinary(.add, subtotal, either))));
    final main = HirFunction('main', const [])..define([code]);
    final module = HirModule(main, [main, knownFalse, knownTrue, mixed]);
    verifyHir(module);
    expect(HirInterpreter(module).run(), 10);

    final optimized = optimizeProgram(
      module,
      enabled: const {Optimization.devirtualize},
    );
    verifyHir(optimized);
    expect(HirInterpreter(optimized).run(), 10);
    expect(
      knownFalse.blocks.any((block) => block.terminator is HirBranch),
      isFalse,
    );
    expect(
      knownTrue.blocks.any((block) => block.terminator is HirBranch),
      isFalse,
    );
    expect(mixed.blocks.any((block) => block.terminator is HirBranch), isTrue);
  });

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
