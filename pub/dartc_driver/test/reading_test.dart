import 'dart:io';

import 'package:dartc_analysis/dartc_analysis.dart' show Checks, Library;
import 'package:dartc_driver/dartc_driver.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

void main() {
  test('what is found out first does not change the program', () async {
    final work = Directory.systemTemp.createTempSync('dartc-reading-');
    addTearDown(() => work.deleteSync(recursive: true));
    final file = File('${work.path}/main.dart')
      ..writeAsStringSync('''
import 'dart:async';
import 'dart:collection';
import 'dart:convert';

Future<void> main(List<String> arguments) async {
  final counts = SplayTreeMap<String, int>((a, b) => b.compareTo(a));
  for (final word in arguments.expand((a) => a.split(RegExp(' +')))) {
    counts.update(word, (n) => n + 1, ifAbsent: () => 1);
  }
  final lines = Stream.fromIterable(counts.entries)
      .map((e) => jsonEncode({e.key: e.value}))
      .timeout(const Duration(seconds: 1));
  await for (final line in lines) print(line);
  scheduleMicrotask(() => print(Queue.of(counts.values)));
}
''');
    final standard = StandardLibraries.read(
      Directory.current.uri.resolve('../../'),
    );

    /// The program if [libraries] are looked at before what it needs.
    Future<List<int>> build(
      Iterable<Library> Function(List<Library> all) libraries,
    ) async {
      final program = Program.load(file.path, standard);
      final checks = Checks(program.tables);
      for (final library in libraries(program.tables.libraries.all)) {
        expect(checks.failuresIn(library), isEmpty);
      }
      final plan = ObjectPlan(target: .linuxX64);
      await plan.readCommand(program);
      final image = await plan.command(
        identifier: 'reading',
        namesFunctions: false,
      )();
      return image.bytes;
    }

    final onDemand = await build((_) => const []);
    expect(await build((all) => all), onDemand);
    expect(await build((all) => all.reversed), onDemand);
  });
}
