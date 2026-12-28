import 'dart:io';

import 'package:dartc_packages/dartc_packages.dart';
import 'package:test/test.dart';

import 'support/project.dart';

void main() {
  useProject();

  test('packages are there until something is newer', () async {
    final app = path('app');
    expect(isConfigured(app), isTrue, reason: 'There is no package.');
    package('near', 'near', {});
    package('app', 'app', {
      'near': {'path': '../near'},
    });
    write('app/lib/app.dart', '');
    expect(isConfigured(app), isFalse);
    await get();
    expect(isConfigured(app), isTrue);
    expect(isConfigured(path('app/lib')), isTrue);
    expect(isConfigured(path('app/none/here')), isTrue);
    for (final name in [
      'app/pubspec.yaml',
      'app/pubspec.lock',
      'near/pubspec.yaml',
    ]) {
      age(name, hours: 1);
      expect(isConfigured(app), isFalse, reason: name);
      age(name, hours: -1);
      expect(isConfigured(app), isTrue, reason: name);
    }
    Directory(path('near')).deleteSync(recursive: true);
    expect(isConfigured(app), isFalse);
  });

  test('another tool can write it, and may write no lock file', () async {
    final app = path('app');
    package('app', 'app', {});
    await get();
    File(path('app/.dart_tool/dartc/packages')).deleteSync();
    expect(isConfigured(app), isTrue);
    age('app/pubspec.lock', hours: 1);
    expect(isConfigured(app), isFalse);
    File(path('app/pubspec.lock')).deleteSync();
    expect(isConfigured(app), isTrue);
    age('app/pubspec.yaml', hours: 1);
    expect(isConfigured(app), isFalse);
  });

  test('files with overrides count, of all members', () async {
    package('near', 'near', {});
    package('app', 'app', {}, {
      'workspace': ['a'],
    });
    package('app/a', 'a', {}, {'resolution': 'workspace'});
    await get();
    final file = File(path('app/a/pubspec_overrides.yaml'));
    write('app/a/pubspec_overrides.yaml', '''
dependency_overrides:
  near:
    path: ${path('near')}
''');
    file.setLastModifiedSync(DateTime(2000));
    expect(isConfigured(path('app')), isFalse);
    expect(await get(), ['+ near 0.0.0', '1']);
    file.setLastModifiedSync(DateTime(2000));
    expect(isConfigured(path('app')), isTrue);
    // A package at an absolute path can change, other than those in the cache.
    age('near/pubspec.yaml', hours: 1);
    expect(isConfigured(path('app')), isFalse);
    age('near/pubspec.yaml', hours: -1);
    file.deleteSync();
    expect(isConfigured(path('app')), isFalse);
  });

  _sharedDirectories();
}

void _sharedDirectories() {
  test('a new package counts where a workspace names a directory', () async {
    package('app/pub/a', 'a', {}, {'resolution': 'workspace'});
    package('app', 'app', {}, {
      'workspace': ['pub/*'],
    });
    await get();
    expect(isConfigured(path('app')), isTrue);
    // Later than what was written, by more than file systems round.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    package('app/pub/b', 'b', {}, {'resolution': 'workspace'});
    expect(isConfigured(path('app')), isFalse);
  });

  test('a package in another one is none of its packages', () async {
    package('app', 'app', {});
    await get();
    package('app/example', 'example', {});
    expect(isConfigured(path('app/example')), isFalse);
    write('app/.dart_tool/package_config.json', '{"flutterRoot": ""}');
    expect(isConfigured(path('app/example')), isTrue);
  });
}

/// Makes the file at [name] older or newer than what was written.
void age(String name, {required int hours}) =>
    File(path(name))
        .setLastModifiedSync(DateTime.now().add(Duration(hours: hours)));
