import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:dartc_driver/dartc_driver.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

void main() {
  test('when a library is read does not change the program', () async {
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

    /// The program if the first library that it needs brings [others] along.
    Future<List<int>> build(
      Iterable<LibraryElement> Function(List<LibraryElement> all) others,
    ) async {
      final program = await Program.load(file.path, standard);
      final (:own, standard: known, :read) = program.sources;
      final left = {...own, ...known};
      List<CompilationUnit> once(LibraryElement library) => [
        for (final each in [...others(left.toList()), library])
          if (left.remove(each)) ...read(each),
      ];
      final plan = ObjectPlan(target: .linuxX64);
      await plan.readCommand((
        own: own,
        standard: known,
        read: once,
      ), program.library.entryPoint!);
      final image = await plan.command(
        identifier: 'reading',
        namesFunctions: false,
      )();
      await program.close();
      return image.bytes;
    }

    final onDemand = await build((_) => const []);
    expect(await build((all) => all), onDemand);
    expect(await build((all) => all.reversed), onDemand);
  });
}
