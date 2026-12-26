import 'dart:io';

import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

/// Functions that test for a type have its key in their names, so one key for
/// two classes gives both the answer of one.
void main() {
  test('each class of the libraries has a key of its own', () {
    final work = Directory.systemTemp.createTempSync('dartc-keys-');
    addTearDown(() => work.deleteSync(recursive: true));
    final file = File('${work.path}/main.dart')
      ..writeAsStringSync('''
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
void main() {}
''');
    final standard = StandardLibraries.read(
      Directory.current.uri.resolve('../../'),
    );
    final root = Model(Program.load(file.path, standard).tables).root;
    final classes = [
      for (final library in sourcesOf(root).standard)
        ...library.declarations.whereType<InterfaceElement>(),
    ];
    final byKey = <String, List<InterfaceElement>>{};
    for (final c in classes) {
      (byKey[c.thisType.key] ??= []).add(c);
    }
    expect(classes.length, greaterThan(500));
    expect({
      for (final MapEntry(:key, :value) in byKey.entries)
        if (value.length > 1) key: [for (final c in value) '${c.library.uri}'],
    }, isEmpty);
  });
}
