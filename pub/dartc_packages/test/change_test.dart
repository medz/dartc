import 'package:dartc_packages/dartc_packages.dart';
import 'package:test/test.dart';

import 'support/project.dart';

Future<List<String>> _add(List<String> packages, {bool isDev = false}) => get(
  change: Change(added: packages, isDev: isDev),
);

String _pubspec([String packages = '']) =>
    'name: app\nenvironment:\n  sdk: ^3.14.0\n$packages';

/// What `pubspec.yaml` has after its environment.
String get _packages => read('app/pubspec.yaml').split('^3.14.0\n').last;

void main() {
  useProject();
  group('add', _adds);
  group('add', _addsFrom);
  group('update', _updates);

  test('remove takes packages away, from the lock file too', () async {
    server
      ..add('one', '1.0.0', dependencies: {'two': 'any'})
      ..add('two', '1.0.0');
    write('app/pubspec.yaml', _pubspec('dependencies:\n  one: ${_from()}\n'));
    await get();
    expect(await get(change: const Change(removed: ['one'])), [
      '- one',
      '- two',
      '0',
    ]);
    expect(_packages, '');
    await expectLater(
      get(change: const Change(removed: ['one'])),
      fails('pubspec.yaml does not name one.'),
    );
  });
}

String _from([String? version]) =>
    '{hosted: "${server.url}"${version == null ? '' : ', version: $version'}}';

void _adds() {
  test('takes the latest version that fits, or what is said', () async {
    server
      ..add('one', '1.0.0', dependencies: {'more': 'any'})
      ..add('one', '1.2.0', dependencies: {'more': 'any'})
      ..add('one', '2.0.0', sdk: '^4.0.0')
      ..add('two', '1.0.0')
      ..add('two', '2.0.0')
      ..add('more', '1.0.0');
    // The server is one that the user wrote.
    final before = _pubspec('''
dependencies:
  one: ${_from('^1.0.0')}
  two: ${_from()}
''');
    write('app/pubspec.yaml', before);
    await expectLater(_add(['one', '../far']), fails(contains('There is no ')));
    expect(read('app/pubspec.yaml'), before);
    expect(await _add(['one']), [
      '+ one 1.2.0',
      '+ two 2.0.0',
      '+ more 1.0.0',
      '3',
    ]);
    expect(await _add(['two@^1.0.0'], isDev: true), [
      'two 2.0.0 -> 1.0.0',
      '3',
    ]);
    expect(_packages, '''
dependencies:
  one:
    hosted: ${server.url}
    version: ^1.2.0
dev_dependencies:
  two:
    hosted: ${server.url}
    version: ^1.0.0
''');
    expect(await _add(['two']), ['two 1.0.0 -> 2.0.0', '3']);
    expect(_packages, isNot(contains('dev_dependencies')));
    // It tells of what is added, even if that changes nothing.
    expect(await _add(['two']), ['two 2.0.0 is there already', '3']);
  });
}

void _addsFrom() {
  test('takes a directory, from where the user is', () async {
    package('near', 'near', {});
    package('app/pub/far', 'far', {});
    write('app/pubspec.yaml', _pubspec());
    expect(
      await get(
        at: 'app/pub',
        change: Change(added: ['./far', path('near')]),
      ),
      ['+ far 0.0.0', '+ near 0.0.0', '2'],
    );
    expect(_packages, '''
dependencies:
  far:
    path: pub/far
  near:
    path: ${path('near')}
''');
    await get(
      at: 'app/pub',
      change: const Change(added: ['../../near']),
    );
    expect(_packages, contains('path: ../near\n'));
  });

  test('changes only the member of a workspace that it is in', () async {
    server.add('one', '1.0.0');
    write('app/pubspec.yaml', _pubspec('workspace: [a]\n'));
    final root = read('app/pubspec.yaml');
    write(
      'app/a/pubspec.yaml',
      '${_pubspec('dependencies:\n  one: ${_from()}\n')}resolution: workspace\n'
          .replaceFirst('app', 'a'),
    );
    await get(
      at: 'app/a/lib/..',
      change: const Change(added: ['one']),
    );
    expect(read('app/pubspec.yaml'), root);
    expect(read('app/a/pubspec.yaml'), contains('version: ^1.0.0'));
  });

  for (final text in ['a b', 'dev:one', 'one@', 'one@new', '-one']) {
    test('does not understand $text', () async {
      write('app/pubspec.yaml', _pubspec());
      await expectLater(
        _add([text]),
        fails(startsWith('$text is no package.')),
      );
    });
  }
}

void _updates() {
  setUp(() async {
    server
      ..add('one', '1.0.0')
      ..add('two', '1.0.0');
    write(
      'app/pubspec.yaml',
      _pubspec('''
dependencies:
  one:
    hosted: ${server.url}
    version: ^1.0.0
  two:
    hosted: ${server.url}
    version: ^1.0.0
'''),
    );
    await get();
    server
      ..add('one', '1.1.0')
      ..add('one', '2.0.0')
      ..add('two', '1.1.0');
  });

  test('goes to the latest versions of all, or of some', () async {
    final before = _packages;
    expect(await get(), ['2']);
    expect(await get(change: const Change(updated: ['two'])), [
      'two 1.0.0 -> 1.1.0',
      '2',
    ]);
    expect(await get(change: const Change(updated: [])), [
      'one 1.0.0 -> 1.1.0',
      '2',
    ]);
    expect(_packages, before);
    await expectLater(
      get(change: const Change(updated: ['three'])),
      fails('Nothing here needs three.'),
    );
  });

  test('goes beyond what is allowed only when asked to', () async {
    const beyond = Change(updated: [], goesBeyond: true);
    expect(await get(change: beyond), [
      'one 1.0.0 -> 2.0.0',
      'two 1.0.0 -> 1.1.0',
      '2',
    ]);
    expect(_packages, contains('version: ^2.0.0\n  two:'));
    expect(_packages, contains('version: ^1.0.0\n'));
    expect(await get(change: beyond), ['2']);
  });

  _updatesOnly();
}

void _updatesOnly() {
  test('leaves the versions of a package in a directory', () async {
    write(
      'near/pubspec.yaml',
      'name: near\nversion: 2.0.0\nenvironment:\n  sdk: ^3.14.0\n',
    );
    write(
      'app/pubspec.yaml',
      _pubspec('dependencies:\n  near: {path: ../near, version: ^1.0.0}\n'),
    );
    await expectLater(
      get(change: const Change(updated: [], goesBeyond: true)),
      fails(contains('near ^1.0.0')),
    );
  });

  test('goes beyond in both sections that name a package', () async {
    final one = 'one: ${_from('^1.0.0')}';
    write(
      'app/pubspec.yaml',
      _pubspec('dependencies:\n  $one\ndev_dependencies:\n  $one\n'),
    );
    await get(change: const Change(updated: [], goesBeyond: true));
    expect('^2.0.0'.allMatches(read('app/pubspec.yaml')), hasLength(2));
    expect(await get(), ['1']);
  });

  test('changes no member if one of them cannot be changed', () async {
    final root = '${_pubspec()}workspace: [a]\n$_packages';
    write('app/pubspec.yaml', root);
    write(
      'app/a/pubspec.yaml',
      '${_pubspec().replaceFirst('app', 'a')}resolution: workspace\n'
          'dependencies: {one: ${_from('^1.0.0')}}\n',
    );
    await expectLater(
      get(change: const Change(updated: [], goesBeyond: true)),
      fails(contains('cannot change')),
    );
    expect(read('app/pubspec.yaml'), root);
  });

  test('leaves the versions of a package in the workspace', () async {
    write('app/pubspec.yaml', '${_pubspec()}workspace: [a, b]\n');
    final a = _pubspec('dependencies:\n  b: ^1.0.0\n');
    for (final (name, text) in [
      ('a', a),
      ('b', '${_pubspec()}version: 2.0.0\n'),
    ]) {
      write(
        'app/$name/pubspec.yaml',
        '${text.replaceFirst('app', name)}resolution: workspace\n',
      );
    }
    await expectLater(
      get(change: const Change(updated: [], goesBeyond: true)),
      fails(contains('b ^1.0.0')),
    );
  });
}
