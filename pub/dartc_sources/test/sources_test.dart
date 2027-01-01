import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler.dart' show CompileFailure;
import 'package:dartc_analysis/dartc_analysis.dart' show DeclarationId;
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

import 'support/constants.dart';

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
  group('releases', _releases);
  group('errors', _errors);
  group('places', _places);
}

void _programs() {
  // specification/dartLangSpec.tex, Configurable URIs.
  test('the environment decides constants and configurable imports', () {
    _write('web.dart', "const where = 'web';");
    _write('native.dart', "const where = 'native';");
    final path = _write('main.dart', '''
import 'web.dart' if (dart.library.io) 'native.dart';
const place = where;
const name = String.fromEnvironment('name');
const io = bool.fromEnvironment('dart.library.io');
const list = bool.fromEnvironment('dart.library.typed_data');
const web = bool.fromEnvironment('dart.library.html');
const own = bool.fromEnvironment('dartc.library.collector');
''');
    final program = Program.load(path, _standard, declared: {'name': 'given'});
    expect(constantsOf(program), {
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

  test('a package configuration names what package: imports mean', () {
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
    final found = Program.load(path, _standard);
    expect(constantsOf(found), {'used': 'near'});
    final given = Program.load(path, _standard, packages: other);
    expect(constantsOf(given), {'used': 'far'});
  });

  test('a path with a slash in front starts at the libraries of a package', () {
    _write('.dart_tool/package_config.json', '''
{"configVersion": 2, "packages": [
  {"name": "given", "rootUri": "../given/", "packageUri": "lib/",
   "languageVersion": "3.14"}
]}''');
    _write('given/lib/given.dart', "export 'src/used.dart';");
    _write('given/lib/value.dart', 'const value = 1;');
    _write('given/lib/src/used.dart', '''
import '/value.dart';
import 'package:given/value.dart' as same;
const used = identical(value, same.value);
''');
    final path = _write('main.dart', '''
import 'package:given/given.dart';
const all = used;
''');
    expect(constantsOf(Program.load(path, _standard)), {'all': true});
  });
}

void _libraries() {
  test('a value is what a FutureOr of its type takes', () {
    final path = _write('main.dart', '''
import 'dart:async';
FutureOr<int> one() => 1;
FutureOr<void> nothing() {}
void main() => print((one(), nothing));
''');
    Program.load(path, _standard);
  });

  test('every public library can be imported', () {
    final path = _write(
      'main.dart',
      [for (final name in StandardLibraries.public) "import 'dart:$name';\n"]
          .join(),
    );
    expect(Program.load(path, _standard).paths, [path]);
  });

  test('a package that they use is not the one of a program', () {
    _write('tls/lib/tls.dart', "const value = 'given';");
    _write('.dart_tool/package_config.json', '''
{"configVersion": 2, "packages": [
  {"name": "tls", "rootUri": "${_work.uri.resolve('tls/')}",
   "packageUri": "lib/", "languageVersion": "3.14"}
]}''');
    final path = _write('main.dart', '''
import 'dart:io';
import 'package:tls/tls.dart';
const used = value;
void main() => SecureSocket.connect('', 0);
''');
    final program = Program.load(path, _standard);
    expect(constantsOf(program), {'used': 'given'});
    expect(program.paths, [path, '${_work.path}/tls/lib/tls.dart']);
    expect(
      _standard.files.keys,
      contains(StandardLibraries.pathInPackage('tls', 'tls.dart')),
    );
  });

  test('packed libraries keep their code and its places', () {
    final packed = unpackLibraries(
      packLibraries(_checkout, Uint8List(0), forTests: true),
      environment: const {},
    );
    expect(packed.files.keys, unorderedEquals(_standard.files.keys));
    final comments = RegExp(r'//.*');
    for (final path in ['core/core.dart', 'io/io.dart']) {
      final [kept, whole] = [
        for (final libraries in [packed, _standard])
          utf8.decode(libraries.files[path]!()),
      ];
      expect(kept.split('\n'), whole.replaceAll(comments, '').split('\n'));
    }
    final path = _write('main.dart', 'void main() => print(1);');
    expect(Program.load(path, packed).paths, [path]);
  });
}

void _releases() {
  test('a release leaves out what is not ready', () {
    final released = unpackLibraries(
      packLibraries(_checkout, Uint8List(0), forTests: false),
      environment: const {},
    );
    for (final name in ['memory', 'thread']) {
      final asked = _write(
        'asked.dart',
        "const has = bool.fromEnvironment('dartc.library.$name');",
      );
      expect(constantsOf(Program.load(asked, _standard)), {'has': true});
      expect(constantsOf(Program.load(asked, released)), {'has': false});
      for (final uri in [
        'dartc:$name',
        'package:dartc_libraries/dartc/$name.dart',
      ]) {
        final path = _write('main.dart', "import '$uri'; void main() {}");
        Program.load(path, _standard);
        expect(
          () => Program.load(path, released),
          throwsA(
            isA<CompileFailure>().having(
              (failure) => failure.problems.single.message,
              'message',
              "no library 'dartc:$name'",
            ),
          ),
        );
      }
    }
  });
}

void _errors() {
  test('every static error is reported at its place', () {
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
    expect(
      () => Program.load(path, _standard),
      _problems([('main.dart', 4, 3), ('part.dart', 2, 13)]),
    );
    expect(
      () => Program.load('${_work.path}/part.dart', _standard),
      _problems([('part.dart', 1, 1)]),
    );
    expect(
      () => Program.load('${_work.path}/absent.dart', _standard),
      _problems([('absent.dart', 1, 1)]),
    );
  });

  test('a library has each part once', () {
    _write('part.dart', "part of 'main.dart';\n");
    final path = _write('main.dart', '''
part 'part.dart';
part 'part.dart';
void main() {}
''');
    expect(
      () => Program.load(path, _standard),
      _problems([('main.dart', 2, 6)]),
    );
  });

  test('a package: import that names no file is an error', () {
    for (final uri in ['package:', 'package://a.dart', 'package:none/a.dart']) {
      final path = _write('main.dart', "import '$uri';\nvoid main() {}\n");
      expect(
        () => Program.load(path, _standard),
        _problems([('main.dart', 1, 8)]),
        reason: uri,
      );
    }
  });

  test('libraries outside the native platform do not exist', () {
    final path = _write('main.dart', "import 'dart:html';\nvoid main() {}\n");
    expect(
      () => Program.load(path, _standard),
      _problems([('main.dart', 1, 8)]),
    );
  });
}

void _places() {
  test('a file with the same names deeper in its path keeps them', () {
    final path = _write('dartc/lib/main.dart', "int x = '';");
    expect(
      () => Program.load(path, _standard),
      _problems([
        (
          'dartc${Platform.pathSeparator}lib${Platform.pathSeparator}main.dart',
          1,
          9,
        ),
      ]),
    );
  });

  test('a file of the standard library is named in its package', () {
    const named = 'package:dartc_libraries/';
    final path = _write('main.dart', 'void use(List<String> list) {}');
    final program = Program.load(path, _standard);
    final tables = program.tables, declarations = tables.declarations;
    final add = declarations
        .inside(DeclarationId(tables.coreClass('List').index))
        .firstWhere((id) => tables.names.text(declarations.name(id)) == 'add');
    final source = declarations.fileOf(add);
    final (path: file, :line, :column) = program.positionAt(
      source,
      source.tree.start(declarations.nodeOf(add)),
    );
    expect(file, startsWith(named));
    final files = _checkout.resolve('pub/dartc_libraries/lib/');
    final text = File.fromUri(files.resolve(file.substring(named.length)))
        .readAsLinesSync();
    expect(text[line - 1].substring(column - 1), startsWith('add('));
  });
}
