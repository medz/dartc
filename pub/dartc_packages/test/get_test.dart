import 'dart:convert';
import 'dart:io';

import 'package:dartc_packages/dartc_packages.dart';
import 'package:test/test.dart';

import 'support/server.dart';

late PackageServer server;
late Directory work;

String path(String name) => '${work.path}/$name';
String read(String name) => File(path(name)).readAsStringSync();
void write(String name, String text) => File(path(name))
  ..createSync(recursive: true)
  ..writeAsStringSync(text);

/// Writes a package that depends on [needs].
void package(
  String at,
  String name,
  Map<String, Object?> needs, [
  Map<String, Object?> more = const {},
]) => write(
  '$at/pubspec.yaml',
  jsonEncode({
    'name': name,
    'environment': {'sdk': '^3.14.0'},
    'dependencies': needs,
    ...more,
  }),
);
Object hosted([String version = 'any']) => {
  'hosted': server.url,
  'version': version,
};

Future<List<String>> get({String at = 'app', bool keepsLock = false}) async {
  final output = StringBuffer();
  await getPackages(
    path(at),
    language: '3.14',
    keepsLock: keepsLock,
    output: output,
    cache: path('cache'),
  );
  return const LineSplitter().convert('$output');
}

Matcher fails(Object message) =>
    throwsA(isA<Exception>().having((it) => '$it', 'text', message));

/// The root of each package, and its version of the language.
Map<String, (String, String)> configured([String at = 'app']) => {
  for (final package
      in (jsonDecode(read('$at/.dart_tool/package_config.json'))
              as Map<String, Object?>)['packages']!
          as List<Object?>)
    if (package case {
      'name': final String name,
      'rootUri': final String root,
      'languageVersion': final String language,
    })
      name: (root, language),
};

void main() {
  setUp(() async {
    server = await PackageServer.start();
    // What a system calls its directory for this can be a link.
    final made = Directory.systemTemp.createTempSync('dartc_packages_');
    work = Directory(made.resolveSymbolicLinksSync());
  });

  tearDown(() async {
    await server.close();
    work.deleteSync(recursive: true);
  });

  group('versions', _versions);
  group('servers', _servers);
  group('failures', _failures);
  group('old versions', _oldVersions);
  group('workspaces', _workspaces);
  test('packages at a path and in a repository', _sources);
}

void _versions() {
  test('gets packages, and later only those that are new', () async {
    server
      ..add('one', '1.0.0')
      ..add('one', '1.1.0', dependencies: {'two': '^1.0.0'})
      ..add('two', '1.0.0', sdk: '>=2.12.0 <3.0.0')
      ..add('two', '1.1.0', sdk: '^3.15.0')
      ..add('two', '1.2.0', isRetracted: true);
    package('app', 'app', {'one': hosted('^1.0.0')});
    expect(await get(), [
      '+ one 1.1.0',
      '+ two 1.0.0',
      '2 packages are ready.',
    ]);
    final host = server.url
        .replaceFirst('http://', '')
        .replaceFirst(':', '%58');
    expect(
      read('cache/hosted/$host/one-1.1.0/lib/one.dart'),
      contains('1.1.0'),
    );
    if (!Platform.isWindows) {
      final one = path('cache/hosted/$host/one-1.1.0');
      expect(File('$one/bin/one.sh').statSync().modeString(), 'rwxr-xr-x');
      expect(File('$one/lib/one.dart').statSync().modeString(), 'rw-r--r--');
    }
    final roots = configured();
    expect(roots['app'], ('../', '3.14'));
    expect(roots['two']!.$2, '2.12');
    expect(
      Directory.fromUri(Uri.parse(roots['two']!.$1)).path,
      endsWith('two-1.0.0'),
    );
    final lock = read('app/pubspec.lock');
    expect(lock, contains('dependency: "direct main"'));
    expect(lock, endsWith('sdks:\n  dart: ">=3.14.0 <4.0.0"\n'));

    // What the lock file names is here, so nobody is asked.
    server
      ..asked.clear()
      ..add('one', '1.2.0');
    expect(await get(keepsLock: true), ['2 packages are ready.']);
    expect(server.asked, isEmpty);
    // On another machine only the archives are missing.
    Directory(path('cache')).deleteSync(recursive: true);
    expect(await get(), ['2 packages are ready.']);
    expect(read('app/pubspec.lock'), lock);

    server.add('three', '1.0.0');
    package('app', 'app', {'one': hosted('^1.0.0'), 'three': hosted()});
    await expectLater(get(keepsLock: true), fails(contains('+ three 1.0.0')));
    expect(read('app/pubspec.lock'), lock);
    expect(await get(), ['+ three 1.0.0', '3 packages are ready.']);
    package('app', 'app', {'three': hosted()});
    expect(await get(), ['- one', '- two', '1 package is ready.']);
  });
}

void _servers() {
  test('takes no archive that is not what it should be', () async {
    server
      ..add('changed', '1.0.0', digest: '0' * 64)
      ..add('outside', '1.0.0', archive: archiveOf({'../evil': ''}))
      ..add('linked', '1.0.0', archive: archiveOf({'link': ''}, type: '2'))
      ..add(
        'sized',
        '1.0.0',
        archive: archiveOf({'more': '9 size=5\n'}, type: 'x'),
      )
      ..add(
        'same',
        '1.0.0',
        archive: archiveOf({'more': '9 path=a\n'}, type: 'g'),
      )
      ..add('cut', '1.0.0', archive: archiveOf({'a': 'b'}).sublist(0, 40));
    for (final (name, message) in [
      ('changed', 'is not the expected one'),
      ('outside', 'a file with the name "../evil"'),
      ('linked', 'a link or a device'),
      ('sized', 'two sizes'),
      ('same', 'one name for all'),
      ('cut', 'cut 1.0.0'),
    ]) {
      package('app', 'app', {name: hosted()});
      await expectLater(get(), fails(contains(message)), reason: name);
    }
    // A lock file can be without a digest, and then the server tells it.
    package('app', 'app', {'changed': hosted()});
    write('app/pubspec.lock', '''
packages:
  changed:
    description: {name: changed, url: "${server.url}"}
    source: hosted
    version: "1.0.0"
''');
    await expectLater(get(), fails(contains('is not the expected one')));
    File(path('app/pubspec.lock')).deleteSync();
    final left = Directory(path('cache')).listSync(recursive: true);
    expect(left.whereType<File>(), isEmpty);
    expect(File(path('app/pubspec.lock')).existsSync(), false);
  });
}

void _failures() {
  test(
    'asks again where a server is busy, and tells what is missing',
    () async {
      server
        ..add('one', '1.0.0')
        ..refusals = 2;
      package('app', 'app', {'one': hosted()});
      expect(await get(), ['+ one 1.0.0', '1 package is ready.']);
      package('app', 'app', {'none': hosted()});
      await expectLater(
        get(),
        fails(contains('none from ${server.url} cannot be found')),
      );
      package('app', 'app', {'one': hosted('^2.0.0')});
      await expectLater(
        get(),
        fails(contains('there is no version of one from ${server.url} ^2.0.0')),
      );
      package('app', 'app', {
        'flutter': {'sdk': 'flutter'},
      });
      await expectLater(get(), fails(contains('of the flutter SDK')));
      package('app', 'app', {}, {
        'dev_dependencies': {
          'flutter_test': {'sdk': 'flutter'},
        },
      });
      await expectLater(get(), fails(contains('of the flutter SDK')));
      for (final (needs, more, message) in [
        ({'app': 'any'}, <String, Object?>{}, 'cannot need itself'),
        (
          <String, Object?>{},
          {'workspace': <String, Object?>{}},
          'Expected a list',
        ),
        (
          <String, Object?>{},
          {
            'workspace': ['.'],
          },
          'names . twice',
        ),
        (
          {
            'a': {
              'git': {'url': 'a:b', 'path': 'c/../../d'},
            },
          },
          <String, Object?>{},
          'not in the repository',
        ),
        (
          <String, Object?>{},
          {
            'environment': {'sdk': '>=3.14.0 <3.0.0'},
          },
          'a Dart SDK none',
        ),
      ]) {
        package('app', 'app', needs, more);
        await expectLater(get(), fails(contains(message)), reason: message);
      }
      package('app', 'app', {'../evil': 'any'});
      await expectLater(get(), fails(contains('no name of a package')));
    },
  );
}

void _oldVersions() {
  test('an older version does where a newer one cannot be used', () async {
    server
      ..add('needy', '1.0.0')
      ..add('needy', '2.0.0', dependencies: {'none': 'any'})
      ..add('old', '1.0.0')
      ..add('old', '2.0.0', sdk: '>=2.7.0 <4.0.0')
      ..add('old', '3.0.0', sdk: 'any');
    package('app', 'app', {'needy': hosted(), 'old': hosted()});
    expect(await get(), [
      '+ needy 1.0.0',
      '+ old 1.0.0',
      '2 packages are ready.',
    ]);
  });
}

void _workspaces() {
  test('a member has no configuration of its own', () async {
    package('app/a', 'a', {});
    await get(at: 'app/a');
    package('app/a', 'a', {}, {'resolution': 'workspace', 'version': '1.0.0'});
    const workspace = {
      'workspace': ['a'],
    };
    package('app', 'root', {'a': '^1.0.0'}, workspace);
    await get();
    for (final name in ['package_config', 'package_graph']) {
      expect(File(path('app/a/.dart_tool/$name.json')).existsSync(), false);
    }
    package('app/a', 'a', {});
    await expectLater(get(), fails(contains('and a is none')));
    package('b', 'b', {}, {'resolution': 'workspace'});
    package('app', 'root', {}, {
      'workspace': ['../b'],
    });
    await expectLater(get(), fails(contains('and ../b is none')));
    package('app/a', 'a', {}, {'resolution': 'workspace', 'version': '1.0.0'});
    // The root can still not take a version that it does not want.
    package('app', 'root', {'a': '^2.0.0'}, workspace);
    await expectLater(get(), fails(contains('a ^2.0.0')));
  });

  test('a workspace shares versions, and an override wins', () async {
    server
      ..add('one', '1.0.0')
      ..add('one', '2.0.0')
      ..add('one', '3.0.0');
    package('app', 'root', {}, {
      'workspace': ['pub/*', 'tool'],
      'dependency_overrides': {'one': hosted('2.0.0')},
    });
    const member = {'resolution': 'workspace'};
    package('app/pub/a', 'a', {'one': hosted('^1.0.0'), 'b': 'any'}, member);
    package('app/pub/b', 'b', {'one': hosted('^3.0.0')}, member);
    package('app/tool', 'tools', {}, member);
    expect(await get(at: 'app/pub/b'), ['+ one 2.0.0', '1 package is ready.']);
    expect(read('app/pubspec.lock'), contains('"direct overridden"'));
    expect(configured()['b'], ('../pub/b', '3.14'));
    expect(configured().keys, ['a', 'b', 'one', 'root', 'tools']);
    expect(jsonDecode(read('app/pub/a/.dart_tool/pub/workspace_ref.json')), {
      'workspaceRoot': '../../../..',
    });

    // The file beside a pubspec.yaml is for what stays on one machine.
    write(
      'app/pubspec_overrides.yaml',
      jsonEncode({
        'dependency_overrides': {'one': hosted('3.0.0')},
      }),
    );
    expect(await get(), ['> one 3.0.0 (was 2.0.0)', '1 package is ready.']);

    // It can also take a member out of the workspace for a while.
    write('app/pub/b/pubspec_overrides.yaml', 'resolution:\n');
    final shared = read('app/pubspec.lock');
    expect(await get(at: 'app/pub/b'), ['+ one 3.0.0', '1 package is ready.']);
    expect(configured('app/pub/b').keys, ['b', 'one']);
    expect(read('app/pubspec.lock'), shared);
  });

  test('only one package of a workspace overrides another', () async {
    package('app', 'root', {}, {
      'workspace': ['a'],
      'dependency_overrides': {'one': '1.0.0'},
    });
    package('app/a', 'a', {}, {
      'resolution': 'workspace',
      'dependency_overrides': {'one': '2.0.0'},
    });
    await expectLater(get(), fails(contains('override one, one of them in a')));
  });
}

Future<void> _sources() async {
  server.add('one', '1.0.0');
  package('near', 'near', {
    'one': hosted(),
    'far': {'path': path('far')},
  });
  package('far', 'far', {});
  package('repository/a', 'a', {
    'b': {'path': '../b'},
  });
  package('repository/b', 'b', {});
  String git(List<String> arguments) {
    final result = Process.runSync('git', [
      ...['-C', path('repository')],
      ...['-c', 'user.name=test', '-c', 'user.email=test@example.com'],
      ...arguments,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return (result.stdout as String).trim();
  }

  String commit(String message) {
    git(['add', '.']);
    git(['commit', '--quiet', '-m', message]);
    return git(['rev-parse', 'HEAD']);
  }

  git(['init', '--quiet', '--initial-branch=main']);
  final first = commit('first');
  final url = '${Uri.directory(path('repository'))}';
  final needs = {
    'far': {'path': '../far'},
    'near': {'path': '../near'},
    'a': {
      'git': {'url': url, 'ref': 'main', 'path': 'a'},
    },
  };
  package('app', 'app', needs);
  expect(await get(), [
    for (final name in ['a', 'b', 'far', 'near', 'one'])
      '+ $name ${name == 'one' ? '1' : '0'}.0.0',
    '5 packages are ready.',
  ]);
  expect(configured()['near'], ('../../near', '3.14'));
  expect(configured()['b']!.$1, endsWith('/git/repository-$first/b'));
  expect('resolved-ref: '.allMatches(read('app/pubspec.lock')), hasLength(2));

  // The path to a repository starts at the package, wherever one asks.
  package('app', 'app', {
    'b': {
      'git': {'url': '../repository', 'path': 'b'},
    },
  });
  Directory(path('app/lib')).createSync();
  await get(at: 'app/lib');
  expect(read('app/pubspec.lock'), contains('url: "../repository"'));

  package('app', 'app', needs);
  await get();
  // A branch that goes on changes nothing until somebody asks for that.
  write('repository/b/lib/b.dart', '');
  final second = commit('second');
  expect(await get(), ['5 packages are ready.']);
  File(path('app/pubspec.lock')).deleteSync();
  await get();
  expect(configured()['b']!.$1, endsWith('/git/repository-$second/b'));

  // A version that only the branch has makes it go on too.
  package('repository/a', 'a', {}, {'version': '2.0.0'});
  final third = commit('third');
  package('app', 'app', {
    'a': {
      'git': {'url': url, 'ref': 'main', 'path': 'a'},
      'version': '^2.0.0',
    },
  });
  await get();
  expect(configured()['a']!.$1, endsWith('/git/repository-$third/a'));
  if (!Platform.isWindows) await _links(url, commit);
}

Future<void> _links(String url, String Function(String) commit) async {
  Link(path('repository/c')).createSync(path('alias'));
  final fourth = commit('fourth');
  // Not even to what has a longer name than the repository.
  final beside = 'cache/git/repository-$fourth-beside';
  package(beside, 'far', {});
  Link(path('alias')).createSync(path(beside));
  package('app', 'app', {
    'far': {
      'git': {'url': url, 'path': 'c'},
    },
  });
  await expectLater(get(), fails(contains('leads out of its repository')));
}
