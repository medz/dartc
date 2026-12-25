import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:analyzer/dart/element/element.dart';
import 'package:dartc/compiler_api.dart' show CompileFailure;
import 'package:dartc_sources/dartc_sources.dart';
import 'package:dartc_sources/types.dart' show placeOf;
import 'package:test/test.dart';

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

/// What a program compiled with [libraries] knows.
Future<String?> _said(StandardLibraries libraries) async {
  final program = await Program.load(
    _write('main.dart', 'const said = "hello";'),
    libraries,
  );
  final said = program.library.topLevelVariables.single;
  final value = said.computeConstantValue()?.toStringValue();
  await program.close();
  return value;
}

void main() {
  setUpAll(() async {
    final checkout = Directory('pub').existsSync()
        ? Directory.current.uri
        : Directory.current.uri.resolve('../../');
    _packed = await packLibraries(checkout);
  });
  setUp(() {
    final made = Directory.systemTemp.createTempSync('dartc-cache-');
    _work = Directory(made.resolveSymbolicLinksSync());
    addTearDown(() => _work.deleteSync(recursive: true));
  });
  group('the cache', _contents);
  group('the cache', _directory);
  group('a package', _packages);
}

/// The place of everything with a body in the libraries that [program] reaches.
List<String> _places(Program program) => [
  for (final library in program.sources.standard)
    for (final member in [
      ...library.topLevelFunctions,
      ...library.getters,
      ...library.setters,
      for (final InstanceElement(:getters, :setters, :methods) in [
        ...library.classes,
        ...library.enums,
        ...library.extensions,
        ...library.extensionTypes,
        ...library.mixins,
      ]) ...[...getters, ...setters, ...methods],
      for (final InterfaceElement(:constructors) in [
        ...library.classes,
        ...library.enums,
        ...library.extensionTypes,
      ])
        ...constructors,
    ])
      '$member ${placeOf(member)}',
]..sort();

void _contents() {
  test('holds what the compiler knows since it was built', () async {
    final path = _write(
      'main.dart',
      [
        for (final name in [...StandardLibraries.public, 'dartc.collector'])
          "import 'dart:$name';\n",
      ].join(),
    );
    final directory = '${_work.path}/some/where';
    final libraries = _kept(directory);
    Future<List<String>> places(StandardLibraries libraries) async =>
        _places(await Program.load(path, libraries));

    final linked = await places(unpackLibraries(_packed, environment: {}));
    expect(linked, isNotEmpty);
    expect(await places(libraries), linked);
    final files = {
      for (final file in Directory(directory).listSync().cast<File>())
        file.uri.pathSegments.last: file.readAsBytesSync(),
    };
    expect(files.keys, unorderedEquals(libraries.outlines.values.toSet()));
    files.forEach((name, bytes) => expect(cacheName(bytes), name));
    expect(await places(libraries), linked);
  });

  test('leaves an error where the program has it', () async {
    final path = _write(
      'main.dart',
      "import 'dart:collection';\nconst view = MapView();\n",
    );
    // What cannot be computed is in the class.
    for (final _ in ['linked', 'read']) {
      await expectLater(
        Program.load(path, _kept('${_work.path}/cache')),
        throwsA(
          isA<CompileFailure>().having(
            (failure) => {
              for (final problem in failure.problems)
                (problem.line, problem.column),
            },
            'places',
            {(2, 14), (2, 22)},
          ),
        ),
      );
    }
  });

  test('is only as good as its bytes', () async {
    final directory = '${_work.path}/cache';
    Future<void> compiles() async =>
        expect(await _said(_kept(directory)), 'hello');

    await compiles();
    final file = Directory(directory).listSync().single as File;
    final bytes = file.readAsBytesSync();
    for (final damaged in [
      bytes.sublist(0, bytes.length ~/ 2),
      Uint8List.fromList(bytes)..[bytes.length ~/ 2] ^= 1,
    ]) {
      file.writeAsBytesSync(damaged);
      await compiles();
      expect(file.readAsBytesSync(), bytes);
      // The next one reads it, and so writes none.
      final earlier = DateTime.now().subtract(const Duration(hours: 1));
      file.setLastModifiedSync(earlier);
      final written = file.lastModifiedSync();
      await compiles();
      expect(file.lastModifiedSync(), written);
    }
  });
}

void _directory() {
  test('is not needed', () async {
    final file = _write('file', '');
    for (final directory in [file, '$file/below']) {
      expect(await _said(_kept(directory)), 'hello');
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

  test('serves compilations that start together', () async {
    final path = _write('main.dart', 'const said = "hello";');
    final directory = '${_work.path}/cache', text = _packed;
    await [
      for (var i = 0; i < 4; i++)
        Isolate.run(() async {
          final libraries = unpackLibraries(
            text,
            environment: {'DARTC_CACHE': directory},
          );
          await (await Program.load(path, libraries)).close();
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
    await _said(_kept(directory));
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
    await _said(_kept(directory));
    expect(used.lastModifiedSync().isAfter(longAgo), isTrue);
  });
}

/// Writes a program and the package `used` that it imports, with [unused] in
/// a function that nothing calls. Gives the path of the program.
String _withPackage(String unused) {
  _write('used/lib/part.dart', "part of 'used.dart';\n$unused\n");
  _write('used/lib/used.dart', "part 'part.dart';\nint used() => 1;\n");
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
    "import 'package:app/app.dart';\nvoid main() => print(used());\n",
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

  test('is checked whenever its files change', () async {
    for (final directory in ['${_work.path}/cache', '']) {
      Future<void> loads(String unused) async {
        final path = _withPackage(unused);
        final program = await Program.load(path, _kept(directory));
        final MapEntry(key: library, value: units) = {
          for (final library in program.sources.own)
            library: program.sources.read(library),
        }.entries.last;
        expect('${library.uri}', 'package:used/used.dart');
        expect(units.map((unit) => '$unit').join(), contains('int used()'));
        await program.close();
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
        await expectLater(() => loads(wrong), refuses);
      }
      for (final _ in ['first', 'again']) {
        await loads(right);
      }
      await expectLater(() => loads(wrong), refuses);
    }
  });

  test('is recorded without errors, but not that of the program', () async {
    final directory = '${_work.path}/cache';
    Future<void> load(String unused) async =>
        (await Program.load(_withPackage(unused), _kept(directory))).close();

    await load(right);
    final record = records(directory).single;
    expect(record, contains('package:used/used.dart '));
    expect(record, isNot(contains('package:app/')));
    // The first one linked the libraries, which must not make a difference.
    await load(right);
    expect(records(directory), {record});
    await expectLater(() => load(wrong), throwsA(isA<CompileFailure>()));
    expect(records(directory), {record});
    await load('$right\n');
    expect(records(directory), hasLength(2));
  });
}
