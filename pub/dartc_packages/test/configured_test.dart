import 'dart:io';

import 'package:dartc_packages/dartc_packages.dart';
import 'package:test/test.dart';

import 'support/project.dart';

void main() {
  useProject();

  /// Makes the file at [name] older or newer than what was written.
  void age(String name, {required int hours}) =>
      File(path(name))
          .setLastModifiedSync(DateTime.now().add(Duration(hours: hours)));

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
    // What is written anew without a change counts.
    age('app/.dart_tool/package_config.json', hours: -2);
    expect(isConfigured(app), isFalse);
    await get();
    expect(isConfigured(app), isTrue);
    Directory(path('near')).deleteSync(recursive: true);
    expect(isConfigured(app), isFalse);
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
