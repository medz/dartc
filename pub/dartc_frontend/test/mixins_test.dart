import 'dart:io';

import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:dartc_ir/mir.dart' show ClassTag;
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

void main() {
  test('a member of a mixin reads what its own class has', () async {
    final dir = Directory.systemTemp.createTempSync('dartc-mixins-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/main.dart')
      ..writeAsStringSync('''
mixin Sums<S extends Sums<S>> {
  int part(int i);
  int total(int n) {
    var sum = 0;
    for (var i = 0; i < n; i++) {
      sum += part(i);
    }
    return sum;
  }
}
final class Twice(final int by) with Sums<Twice> {
  int part(int i) => 2 * i * by;
}
final class Less(final int by) with Sums<Less> {
  int part(int i) => i - by;
}
void main() { print(Twice(3).total(4) + Less(5).total(6)); }
''');
    final program = await Program.load(
      file.path,
      StandardLibraries.read(Directory.current.uri.resolve('../../')),
    );
    final mir = LibraryMir(
      machine: (
        isDarwin: true,
        isMobile: false,
        isWindows: false,
        isArm64: true,
      ),
      program.units,
      entry: program.library.entryPoint!,
      standard: program.standard,
    );
    final totals = await mir
        .command()
        .where((f) => mir.declarations[f.declaration]?.name == 'total')
        .toList();
    expect(totals, hasLength(2));
    for (final total in totals) {
      final ops = total.blocks.expand((b) => b.definitions).map((d) => d.$2);
      expect(ops.whereType<ClassTag>(), isEmpty);
    }
  });
}
