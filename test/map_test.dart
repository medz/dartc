/// Tests tool/map.dart, which tells what the bytes of a file that dartc links
/// hold.
library;

import 'dart:io';

import 'package:test/test.dart';

import '../tool/map.dart' as map;
import 'support/compile.dart';

/// Keeps what the tool prints out of the report of the tests.
final class _Output() implements Stdout {
  @override
  void write(Object? object) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory work;
  // Where the packages of the checkout resolve.
  setUp(() {
    Directory('build').createSync();
    work = Directory('build').createTempSync('map-').absolute;
  });
  tearDown(() => work.deleteSync(recursive: true));

  // One for each format of files, and one library.
  for (final (target, kind) in const [
    (Target.linuxX64, null),
    (Target.macosArm64, null),
    (Target.windowsX64, null),
    (Target.linuxArm64, LibraryKind.shared),
  ]) {
    test('tells each byte of what dartc writes for ${target.label}', () async {
      final source = File('${work.path}/main.dart')
        ..writeAsStringSync('''
import 'dart:ffi';
import 'package:dartc/interop.dart';

@Export<Int64 Function(Int64)>(symbol: 'digits')
int digits(int n) => '\$n'.length;

void main() => print(digits(1234));
''');
      // A library holds the name of its file, so both have one name.
      final built = '${work.path}/built';
      final told =
          '${(Directory('${work.path}/told')..createSync()).path}/built';
      expect(
        await command([
          source.path,
          '--target=${target.label}',
          if (kind != null) '--kind=${kind.name}',
          '-o',
          built,
        ]),
        (code: 0, output: '', errors: ''),
      );
      // In this isolate, where it costs no second compilation of dartc.
      final totals = _Output();
      await IOOverrides.runZoned(
        () => map.main([
          source.path,
          '--target=${target.label}',
          if (kind != null) '--kind=${kind.name}',
          '-o',
          told,
        ]),
        stdout: () => totals,
      );

      final file = File(told).readAsBytesSync();
      expect(file, File(built).readAsBytesSync());
      var end = 0, ofProgram = 0;
      final rows = File('$told.map').readAsLinesSync().skip(1);
      for (final row in rows) {
        final [offset, bytes, _, library, _, _] = row.split('\t');
        expect(int.parse(offset), end, reason: row);
        expect(int.parse(bytes), greaterThan(0), reason: row);
        end += int.parse(bytes);
        if (library == '${source.uri}') ofProgram += int.parse(bytes);
      }
      expect(end, file.length);
      expect(ofProgram, greaterThan(0));
    });
  }
}
