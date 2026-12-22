import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:dartc/compiler_api.dart' show CompileFailure;
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

late Directory _work;
final _standard = StandardLibraries.read(
  Directory('pub').existsSync()
      ? Directory.current.uri
      : Directory.current.uri.resolve('../../'),
);

String _write(String name, String text) {
  final file = File('${_work.path}/$name');
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(text);
  return file.path;
}

/// The values of the constants that the entry library of [program] gives.
Map<String, Object?> _constants(Program program) => {
  for (final variable in program.library.topLevelVariables)
    if (variable.isConst)
      variable.name!: switch (variable.computeConstantValue()) {
        final value => value?.toStringValue() ?? value?.toBoolValue(),
      },
};

Matcher _problems(List<(String, int, int)> at) => throwsA(
  isA<CompileFailure>().having(
    (failure) => [
      for (final p in failure.problems)
        (p.path.substring(_work.path.length + 1), p.line, p.column),
    ],
    'positions',
    at,
  ),
);

void main() {
  setUp(() {
    final made = Directory.systemTemp.createTempSync('dartc-sources-');
    _work = Directory(made.resolveSymbolicLinksSync());
    addTearDown(() => _work.deleteSync(recursive: true));
  });
  group('programs', _programs);
  group('dart: libraries', _libraries);
  group('errors', _errors);
}

void _programs() {
  // specification/dartLangSpec.tex, Configurable URIs.
  test('the environment decides constants and configurable imports', () async {
    _write('web.dart', "const where = 'web';");
    _write('native.dart', "const where = 'native';");
    final path = _write('main.dart', '''
import 'web.dart' if (dart.library.io) 'native.dart';
const place = where;
const name = String.fromEnvironment('name');
const io = bool.fromEnvironment('dart.library.io');
const list = bool.fromEnvironment('dart.library.typed_data');
const web = bool.fromEnvironment('dart.library.html');
''');
    final program = await Program.load(
      path,
      _standard,
      declared: {'name': 'given'},
    );
    expect(_constants(program), {
      'place': 'native',
      'name': 'given',
      'io': true,
      'list': true,
      'web': false,
    });
    expect(program.paths, [path, '${_work.path}/native.dart']);
  });

  test('a package configuration names what package: imports mean', () async {
    _write('near/lib/value.dart', "const value = 'near';");
    _write('far/lib/value.dart', "const value = 'far';");
    String configuration(String path, String package) => _write(path, '''
{"configVersion": 2, "packages": [
  {"name": "given", "rootUri": "${_work.uri.resolve(package)}",
   "packageUri": "lib/", "languageVersion": "3.14"}
]}''');
    configuration('.dart_tool/package_config.json', 'near/');
    final other = configuration('other.json', 'far/');
    final path = _write('main.dart', '''
import 'package:given/value.dart';
const used = value;
''');
    final found = await Program.load(path, _standard);
    expect(_constants(found), {'used': 'near'});
    final given = await Program.load(path, _standard, packages: other);
    expect(_constants(given), {'used': 'far'});
  });
}

void _libraries() {
  test('a value is what a FutureOr of its type takes', () async {
    final path = _write('main.dart', '''
import 'dart:async';
FutureOr<int> one() => 1;
FutureOr<void> nothing() {}
void main() => print((one(), nothing));
''');
    await expectLater(Program.load(path, _standard), completes);
  });

  test('every public library can be imported', () async {
    final path = _write(
      'main.dart',
      [for (final name in StandardLibraries.public) "import 'dart:$name';\n"]
          .join(),
    );
    expect((await Program.load(path, _standard)).paths, [path]);
  });

  test('our dart: libraries have bodies, std gives declarations', () async {
    final path = _write(
      'main.dart',
      "import 'dart:isolate';\nvoid main() {}\n",
    );
    final program = await Program.load(path, _standard);
    final (:libraries, :read) = program.standard;
    final core = libraries.singleWhere((library) => library.isDartCore);
    expect(await read(core), isNotEmpty);
    expect(libraries.map((l) => '${l.uri}'), isNot(contains('dart:isolate')));
  });

  test('packed libraries keep their code and its lines', () async {
    final packed = unpackLibraries(packLibraries(_standard));
    expect(packed.files.keys, _standard.files.keys);
    final path = _write('main.dart', 'void main() => print(1);');
    Future<List<int>> lines(StandardLibraries libraries) async {
      final program = await Program.load(path, libraries);
      final core = program.library.firstFragment.importedLibraries.single;
      return [
        for (final unit in await program.standard.read(core))
          for (final declaration in unit.declarations)
            unit.lineInfo
                .getLocation(
                  declaration.firstTokenAfterCommentAndMetadata.offset,
                )
                .lineNumber,
      ];
    }

    expect(await lines(packed), await lines(_standard));
  });
}

void _errors() {
  test('every static error is reported at its place', () async {
    _write('part.dart', "part of 'library.dart';\nint wrong = '';\n");
    _write('library.dart', "part 'part.dart';\n");
    final path = _write('main.dart', '''
import 'library.dart';
void main() {
  // ignore: undefined_identifier
  missing;
  print(wrong);
}
''');
    await expectLater(
      Program.load(path, _standard),
      _problems([('main.dart', 4, 3), ('part.dart', 2, 13)]),
    );
    await expectLater(
      Program.load('${_work.path}/part.dart', _standard),
      _problems([('part.dart', 1, 1)]),
    );
    await expectLater(
      Program.load('${_work.path}/absent.dart', _standard),
      _problems([('absent.dart', 1, 1)]),
    );
  });

  test('programs of one session are independent', () async {
    _write('shared.dart', 'int shared() => 1;');
    final bad = _write('bad.dart', "import 'shared.dart';\nint x = '';\n");
    final good = _write(
      'good.dart',
      "import 'shared.dart';\nint x = shared();",
    );
    final sources = Sources(_work.path, _standard);
    await expectLater(sources.load(bad), _problems([('bad.dart', 2, 9)]));
    final program = await sources.load(good);
    expect(
      program.units.expand((u) => u.declarations),
      contains(isA<FunctionDeclaration>()),
    );
  });

  test('libraries outside the native platform do not exist', () async {
    final path = _write('main.dart', "import 'dart:html';\nvoid main() {}\n");
    await expectLater(
      Program.load(path, _standard),
      _problems([('main.dart', 1, 8)]),
    );
  });
}
