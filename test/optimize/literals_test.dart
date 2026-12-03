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
