import 'dart:io';

import 'package:dartc_driver/dartc_driver.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

void main() {
  test(
    'named and process lookups leave the ELF symbol scope unchanged',
    () async {
      final work = Directory.systemTemp.createTempSync('dartc-lookup-');
      addTearDown(() => work.deleteSync(recursive: true));
      const queries = {
        'process': ('process()', ''),
        'named': ("open('./host')", ''),
        'conditional': ('process()', 'if (args.length == 1) side();'),
      };
      for (final MapEntry(key: name, value: (open, branch))
          in queries.entries) {
        final file = File('${work.path}/lookup-$name.dart');
        file.writeAsStringSync('''
import 'dart:ffi';
void side() {
  final optional = DynamicLibrary.open('./optional.so');
  optional.close();
}
void main(List<String> args) {
  $branch
  final lib = DynamicLibrary.$open;
  final run = lib.lookupFunction<Int64 Function(), int Function()>('answer');
  print(run());
  lib.close();
}
''');
      }
      final standard = StandardLibraries.read(
        Directory.current.uri.resolve('../../'),
      );
      for (final name in queries.keys) {
        final path = '${work.path}/lookup-$name.dart';
        final program = await Program.load(path, standard);
        for (final arm in [false, true]) {
          final plan = ObjectPlan(target: arm ? .linuxArm64 : .linuxX64);
          await plan.readCommand(
            program.units,
            program.library.getTopLevelFunction('main')!,
            standard: program.standard,
          );
          final emit = plan.command(
            identifier: 'lookup',
            namesFunctions: false,
          );
          final image = String.fromCharCodes((await emit()).bytes);
          expect(image.contains('./optional.so\x00'), name == 'conditional');
          // The symbol belongs to an external provider. A lookup alone
          // gives no reason to add an unrelated provider to the process.
          expect(image, contains('answer\x00'));
          expect(image, isNot(contains('libm.so.6\x00')));
        }
      }
    },
  );
}
