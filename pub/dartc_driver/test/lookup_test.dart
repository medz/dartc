import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:dartc_driver/dartc_driver.dart';
import 'package:test/test.dart';

void main() {
  test(
    'named and process lookups leave the ELF symbol scope unchanged',
    () async {
      final work = Directory.systemTemp.createTempSync('dartc-lookup-');
      addTearDown(() => work.deleteSync(recursive: true));
      for (final process in [false, true]) {
        final file = File('${work.path}/lookup-$process.dart');
        file.writeAsStringSync('''
import 'dart:ffi';
void main() {
  final lib = DynamicLibrary.${process ? 'process()' : "open('./host')"};
  final run = lib.lookupFunction<Int64 Function(), int Function()>('answer');
  print(run());
  lib.close();
}
''');
      }
      final contexts = AnalysisContextCollection(includedPaths: [work.path]);
      addTearDown(contexts.dispose);
      for (final process in [false, true]) {
        final path = '${work.path}/lookup-$process.dart';
        final session = contexts.contextFor(path).currentSession;
        final unit = (await LibraryResolver(session).resolve(path))!.single;
        for (final arm in [false, true]) {
          final plan = ObjectPlan(
            [unit.units.single.unit],
            target: arm ? .linuxArm64 : .linuxX64,
            entry: unit.element.getTopLevelFunction('main')!,
          );
          final emit = await plan.command(
            identifier: 'lookup',
            namesFunctions: false,
          );
          final image = String.fromCharCodes((await emit()).bytes);
          expect(image, contains('dlsym\x00'));
          expect(image, contains('libc.so.6\x00'));
          expect(image, isNot(contains('libm.so.6\x00')));
        }
      }
    },
  );
}
