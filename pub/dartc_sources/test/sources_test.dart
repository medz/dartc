import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc/compiler_api.dart' show CompileFailure;
import 'package:dartc_sources/dartc_sources.dart';
import 'package:dartc_sources/types.dart' show placeOf;
import 'package:test/test.dart';

late Directory _work;
final _checkout = Directory('pub').existsSync()
    ? Directory.current.uri
    : Directory.current.uri.resolve('../../');
final _standard = StandardLibraries.read(_checkout);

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
  group('places', _places);
}

void _programs() {
  // specification/dartLangSpec.tex, Function Types: the names of the type
  // parameters do not tell two types apart.
  test('function types that are equal have the same hash code', () async {
    final path = _write('main.dart', '''
int named({required int width, String? name}) => 0;
int same({String? name, required int width}) => 1;
T first<T extends num>(T a, List<T> b) => a;
S second<S extends num>(S a, List<S> b) => a;
void main() {}
''');
    final program = await Program.load(path, _standard);
    final [named, same, first, second, _] = [
      for (final f in program.library.topLevelFunctions) f.type,
    ];
    expect({named, same, first, second}, hasLength(2));
    expect(same, named);
    expect(second, first);
  });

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
const own = bool.fromEnvironment('dart.library.dartc.collector');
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
      'own': true,
    });
    final native = '${_work.path}/native.dart';
    expect(program.paths, [path, native]);
    expect(program.imported, {
      native: [native],
    });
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

  test('the bodies of a library are read when they are needed', () async {
    final path = _write(
      'main.dart',
      "import 'dart:isolate';\nvoid main() {}\n",
    );
    final program = await Program.load(path, _standard);
    final (own: _, :standard, :read) = program.sources;
    final core = standard.singleWhere((library) => library.isDartCore);
    expect(read(core), isNotEmpty);
  });

  test('packed libraries keep their code and its places', () async {
    final packed = unpackLibraries(
      await packLibraries(_checkout),
      environment: const {},
    );
    expect(packed.files.keys, _standard.files.keys);
    final path = _write('main.dart', 'void main() => print(1);');
    Future<List<String>> places(StandardLibraries libraries) async {
      final program = await Program.load(path, libraries);
      final core = program.library.firstFragment.importedLibraries.single;
      return [
        for (final unit in program.sources.read(core))
          for (final declaration in unit.declarations)
            '${unit.lineInfo.getLocation(declaration.firstTokenAfterCommentAndMetadata.offset)}',
      ];
    }

    expect(await places(packed), await places(_standard));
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

void _places() {
  test('a file with the same names deeper in its path keeps them', () async {
    final path = _write('dartc/lib/main.dart', "int x = '';");
    await expectLater(
      Program.load(path, _standard),
      _problems([
        (
          'dartc${Platform.pathSeparator}lib${Platform.pathSeparator}main.dart',
          1,
          9,
        ),
      ]),
    );
  });

  // The analyzer looks for the standard library where no real file is.
  test('a file of the standard library is named in its package', () async {
    final path = _write('main.dart', '''
class int {}
void take(int x) {}
void main() => take(1);
void use(List<String> list) {}
''');
    const named = 'package:dartc_libraries/';
    final files = _checkout.resolve('pub/dartc_libraries/lib/');
    await expectLater(
      Program.load(path, _standard),
      throwsA(
        isA<CompileFailure>().having(
          (failure) => failure.problems.single.message,
          'message',
          contains('(where int is defined in ${named}core/int.dart)'),
        ),
      ),
    );
    expect(File.fromUri(files.resolve('core/int.dart')).existsSync(), isTrue);

    _write('main.dart', 'void use(List<String> list) {}');
    final program = await Program.load(path, _standard);
    final list = program.library.topLevelFunctions.single;
    final type = list.formalParameters.single.type as InterfaceType;
    final add = type.element.getMethod('add')!;
    final (path: file, :line, :column) = placeOf(add);
    expect(file, startsWith(named));
    final text = File.fromUri(files.resolve(file.substring(named.length)))
        .readAsLinesSync();
    expect(text[line - 1].substring(column - 1), startsWith('add('));
  });
}
