import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dartc/compiler.dart' show CompileFailure;
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

import 'support/constants.dart';

late Directory _work;

/// The libraries as a compiler has them inside.
late final String _packed;

String _write(String name, String text) {
  final file = File('${_work.path}/$name');
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(text);
  return file.path;
}

/// The libraries of a compiler whose cache is [directory].
StandardLibraries _kept(String directory) =>
    unpackLibraries(_packed, environment: {'DARTC_CACHE': directory});

/// What a program compiled with [libraries] knows by the package that it uses.
Object? _said(StandardLibraries libraries) =>
    constantsOf(Program.load(_withPackage(''), libraries))['said'];

void main() {
  setUpAll(() {
    final checkout = Directory('pub').existsSync()
        ? Directory.current.uri
        : Directory.current.uri.resolve('../../');
    _packed = packLibraries(checkout, Uint8List(0), forTests: false);
  });
  setUp(() {
    final made = Directory.systemTemp.createTempSync('dartc-cache-');
    _work = Directory(made.resolveSymbolicLinksSync());
    addTearDown(() => _work.deleteSync(recursive: true));
  });
  group('the cache', _directory);
  group('the cache', _sharing);
  group('a package', _packages);
}

void _directory() {
  test('is only as good as its bytes', () async {
    final directory = '${_work.path}/cache';
    void compiles() => expect(_said(_kept(directory)), 'hello');

    compiles();
    final file = Directory(directory).listSync().single as File;
    final bytes = file.readAsBytesSync();
    for (final damaged in [
      bytes.sublist(0, bytes.length ~/ 2),
      Uint8List.fromList(bytes)..[bytes.length ~/ 2] ^= 1,
    ]) {
      file.writeAsBytesSync(damaged);
      compiles();
      expect(file.readAsBytesSync(), bytes);
      // The next one reads it, and so writes none.
      final earlier = DateTime.now().subtract(const Duration(hours: 1));
      file.setLastModifiedSync(earlier);
      final written = file.lastModifiedSync();
      compiles();
      expect(file.lastModifiedSync(), written);
    }
  });

  test('is not needed', () async {
    final file = _write('file', '');
    for (final directory in [file, '$file/below']) {
      expect(_said(_kept(directory)), 'hello');
    }
    expect(File(file).lengthSync(), 0);
    for (final environment in [
      <String, String>{},
      {'HOME': '', 'LOCALAPPDATA': ''},
      {'DARTC_CACHE': '', 'HOME': _work.path, 'LOCALAPPDATA': _work.path},
    ]) {
      expect(unpackLibraries(_packed, environment: environment).cache, isNull);
    }
  });
}

void _sharing() {
  test('serves compilations that start together', () async {
    final path = _withPackage('');
    final directory = '${_work.path}/cache', text = _packed;
    await [
      for (var i = 0; i < 4; i++)
        Isolate.run(() {
          final libraries = unpackLibraries(
            text,
            environment: {'DARTC_CACHE': directory},
          );
          Program.load(path, libraries);
        }),
    ].wait;
    final file = Directory(directory).listSync().single as File;
    expect(cacheName(file.readAsBytesSync()), file.uri.pathSegments.last);
  });

  test('drops only its own files, a month after their last use', () async {
    final directory = '${_work.path}/cache';
    final longAgo = DateTime.now().subtract(const Duration(days: 31));
    final name = '${'0' * 64}-0';
    final unused = [_write('cache/$name', ''), _write('cache/$name.7', '')];
    final others = [
      _write('cache/other', ''),
      _write('cache/$name.dart', ''),
      _write('cache/new-project/$name', ''),
    ];
    for (final file in [...unused, ...others]) {
      File(file).setLastModifiedSync(longAgo);
    }
    _said(_kept(directory));
    for (final file in unused) {
      expect(File(file).existsSync(), isFalse, reason: file);
    }
    for (final file in others) {
      expect(File(file).existsSync(), isTrue, reason: file);
    }

    final used = Directory(directory)
        .listSync()
        .whereType<File>()
        .singleWhere((file) => file.lastModifiedSync().isAfter(longAgo));
    used.setLastModifiedSync(longAgo);
    _said(_kept(directory));
    expect(used.lastModifiedSync().isAfter(longAgo), isTrue);
  });
}

/// Writes a program and the package `used` that it imports, with [unused] in
/// a function that nothing calls. Gives the path of the program.
String _withPackage(String unused) {
  _write('used/lib/part.dart', "part of 'used.dart';\n$unused\n");
  _write('used/lib/used.dart', "part 'part.dart';\nconst word = 'hello';\n");
  _write(
    'app/.dart_tool/package_config.json',
    jsonEncode({
      'configVersion': 2,
      'packages': [
        for (final (name, root) in [('app', '../'), ('used', '../../used')])
          {
            'name': name,
            'rootUri': root,
            'packageUri': 'lib/',
            'languageVersion': '3.14',
          },
      ],
    }),
  );
  _write('app/lib/app.dart', "export 'package:used/used.dart';\n");
  return _write(
    'app/bin/main.dart',
    "import 'package:app/app.dart';\nconst said = word;\n",
  );
}

void _packages() {
  const right = 'int unused() => 2;', wrong = "int unused() => '';";

  /// What the cache in [directory] says about packages.
  Set<String> records(String directory) => {
    for (final file in Directory(directory).listSync().cast<File>())
      if (utf8.decode(file.readAsBytesSync(), allowMalformed: true)
          case final text when text.contains('\npackage:'))
        text,
  };

  test('is checked whenever its files change', () {
    for (final directory in ['${_work.path}/cache', '']) {
      void loads(String unused) {
        final path = _withPackage(unused);
        final program = Program.load(path, _kept(directory));
        expect('${program.libraries.last.uri}', 'package:used/used.dart');
      }

      final refuses = throwsA(
        isA<CompileFailure>().having(
          (failure) => [
            for (final problem in failure.problems)
              (problem.path, problem.line, problem.column),
          ],
          'places',
          [(_write('used/lib/part.dart', ''), 2, 17)],
        ),
      );
      for (final _ in ['first', 'again']) {
        expect(() => loads(wrong), refuses);
      }
      for (final _ in ['first', 'again']) {
        loads(right);
      }
      expect(() => loads(wrong), refuses);
    }
  });

  test('is recorded without errors, but not that of the program', () {
    final directory = '${_work.path}/cache';
    void load(String unused) =>
        Program.load(_withPackage(unused), _kept(directory));

    load(right);
    final record = records(directory).single;
    expect(record, contains('package:used/used.dart '));
    expect(record, isNot(contains('package:app/')));
    load(right);
    expect(records(directory), {record});
    expect(() => load(wrong), throwsA(isA<CompileFailure>()));
    expect(records(directory), {record});
    load('$right\n');
    expect(records(directory), hasLength(2));
  });
}
