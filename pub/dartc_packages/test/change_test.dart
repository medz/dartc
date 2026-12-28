import 'package:dartc_packages/dartc_packages.dart';
import 'package:test/test.dart';

import 'support/project.dart';

Future<List<String>> _add(List<String> packages) =>
    get(change: Change(added: [...packages.map(additionOf)]));

String _pubspec([String packages = '']) =>
    'name: app\nenvironment:\n  sdk: ^3.14.0\n$packages';

/// What `pubspec.yaml` has after its environment.
String get _packages => read('app/pubspec.yaml').split('^3.14.0\n').last;

void main() {
  useProject();
  group('add', _adds);
  group('add', _addsWhere);
  group('upgrade', _upgrades);

  test('remove takes packages away, from the lock file too', () async {
    server
      ..add('one', '1.0.0', dependencies: {'two': 'any'})
      ..add('two', '1.0.0');
    write('app/pubspec.yaml', _pubspec('dependencies:\n  one: ${_from()}\n'));
    await get();
    expect(await get(change: const Change(removed: ['one'])), [
      '- one',
      '- two',
      '0 packages are ready.',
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
      ..add('one', '1.0.0')
      ..add('one', '1.2.0')
      ..add('one', '2.0.0', sdk: '^4.0.0')
      ..add('two', '1.0.0')
      ..add('two', '2.0.0');
    package('near', 'near', {});
    write('app/pubspec.yaml', _pubspec());
    expect(
      await _add([
        'one@${_from()}',
        'dev:two@${_from('^1.0.0')}',
        'near@{path: ../near}',
        'override:three@{path: ../three}',
      ]).onError<PackageFailure>((failure, _) => ['$failure']),
      [contains('There is no ')],
    );
    expect(_packages, '');
    expect(
      await _add([
        'one@${_from()}',
        'dev:two@${_from('^1.0.0')}',
        'near@{path: ../near}',
      ]),
      [
        'one: ^1.2.0 in pubspec.yaml',
        '+ near 0.0.0',
        '+ one 1.2.0',
        '+ two 1.0.0',
        '3 packages are ready.',
      ],
    );
    expect(_packages, '''
dependencies:
  near:
    path: ../near
  one:
    hosted: ${server.url}
    version: ^1.2.0
dev_dependencies:
  two:
    hosted: ${server.url}
    version: ^1.0.0
''');
    expect(await get(), ['3 packages are ready.']);
    await expectLater(
      _add(['two@any']),
      fails(
        'two is among the dev_dependencies already. Remove it there first.',
      ),
    );
  });
}

void _addsWhere() {
  test('changes only the member of a workspace that it is in', () async {
    server.add('one', '1.0.0');
    write('app/pubspec.yaml', _pubspec('workspace: [a]\n'));
    final root = read('app/pubspec.yaml');
    write(
      'app/a/pubspec.yaml',
      '${_pubspec()}resolution: workspace\n'.replaceFirst('app', 'a'),
    );
    await get(
      at: 'app/a/lib/..',
      change: Change(added: [additionOf('one@${_from()}')]),
    );
    expect(read('app/pubspec.yaml'), root);
    expect(read('app/a/pubspec.yaml'), contains('version: ^1.0.0'));
  });

  for (final (text, message) in [
    ('a b', 'no name of a package'),
    ('override:one', 'Name the version or the source'),
    ('one@', 'Name the version or the source'),
    ('one@{path: [', 'one@{path: ['),
  ]) {
    test('does not understand $text', () {
      expect(() => additionOf(text), fails(contains(message)));
    });
  }
}

void _upgrades() {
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
    expect(await get(), ['2 packages are ready.']);
    expect(await get(change: const Change(upgraded: ['two'])), [
      '> two 1.1.0 (was 1.0.0)',
      '2 packages are ready.',
    ]);
    expect(await get(change: const Change(upgraded: [])), [
      '> one 1.1.0 (was 1.0.0)',
      '2 packages are ready.',
    ]);
    expect(_packages, before);
    await expectLater(
      get(change: const Change(upgraded: ['three'])),
      fails('Nothing here needs three.'),
    );
  });

  test('goes beyond what is allowed only when asked to', () async {
    const beyond = Change(upgraded: [], goesBeyond: true);
    expect(await get(change: beyond), [
      'one: ^2.0.0 in pubspec.yaml',
      '> one 2.0.0 (was 1.0.0)',
      '> two 1.1.0 (was 1.0.0)',
      '2 packages are ready.',
    ]);
    expect(_packages, contains('version: ^2.0.0\n  two:'));
    expect(_packages, contains('version: ^1.0.0\n'));
    expect(await get(change: beyond), ['2 packages are ready.']);
  });

  _upgradesOnly();
}

void _upgradesOnly() {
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
      get(change: const Change(upgraded: [], goesBeyond: true)),
      fails(contains('near ^1.0.0')),
    );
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
      get(change: const Change(upgraded: [], goesBeyond: true)),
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
      get(change: const Change(upgraded: [], goesBeyond: true)),
      fails(contains('b ^1.0.0')),
    );
  });
}
