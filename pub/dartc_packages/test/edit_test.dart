import 'package:dartc_packages/src/edit.dart';
import 'package:dartc_packages/src/pubspec.dart';
import 'package:test/test.dart';

const _text = '''
name: app # Mine.

# What it needs.
dependencies:
  # For the command line.
  args: ^2.0.0 # Not 3.

  near:
    # Beside it.
    path: ../near

  # The last one.
  yaml: any

environment:
  sdk: ^3.14.0
''';

void main() {
  test('a new package takes its place by the alphabet', () {
    final text = PubspecText(_text)
        .having('dependencies', 'zone', '>=1.0.0 <2.0.0')
        .having('dependencies', 'http', '^1.0.0')
        .having('dependencies', 'alone', 'any')
        .having('dev_dependencies', 'lints', {
          'git': {'url': 'https://a.example/b.git', 'ref': 'true'},
        });
    expect(text.text, '''
name: app # Mine.

# What it needs.
dependencies:
  alone: any
  # For the command line.
  args: ^2.0.0 # Not 3.
  http: ^1.0.0

  near:
    # Beside it.
    path: ../near

  # The last one.
  yaml: any
  zone: ">=1.0.0 <2.0.0"

environment:
  sdk: ^3.14.0
dev_dependencies:
  lints:
    git:
      url: https://a.example/b.git
      ref: "true"
''');
    // Without an order to keep, it comes last.
    expect(
      PubspecText('dependencies:\n    b: any\n    a: any')
          .having('dependencies', 'aa', 'any')
          .text,
      'dependencies:\n    b: any\n    a: any\n    aa: any\n',
    );
    expect(
      PubspecText('dependencies:\r\n').having('dependencies', 'a', 'any').text,
      'dependencies:\r\n  a: any\r\n',
    );
  });

  _changes();
}

void _changes() {
  test('another value leaves the lines around it', () {
    final text = PubspecText(_text)
        .having('dependencies', 'args', '^3.0.0')
        .having('dependencies', 'near', '^1.0.0')
        .without('dependencies', 'yaml');
    expect(text.text, '''
name: app # Mine.

# What it needs.
dependencies:
  # For the command line.
  args: ^3.0.0 # Not 3.

  near: ^1.0.0

  # The last one.

environment:
  sdk: ^3.14.0
''');
    expect(
      PubspecText('a: 1\ndependencies:\n  "b": any\nc: 2\n')
          .without('dependencies', 'b')
          .text,
      'a: 1\nc: 2\n',
    );
  });

  test('a version is not one in a comment', () {
    expect(
      PubspecText('''
dependencies:
  a: # version: 1.0.0
    # version: 1.0.0
    version: ^1.0.0 # Not 2.
    hosted: https://a.example
  b: {hosted: "https://a.example", version: ^1.0.0}
''')
          .needing('dependencies', 'a', '^2.0.0')
          .needing('dependencies', 'b', '^3.0.0')
          .text,
      '''
dependencies:
  a: # version: 1.0.0
    # version: 1.0.0
    version: ^2.0.0 # Not 2.
    hosted: https://a.example
  b: {hosted: "https://a.example", version: ^3.0.0}
''',
    );
  });

  test('what it cannot change stays', () {
    for (final text in [
      'dependencies: {a: any}\n',
      '{"dependencies": {"a": "any"}}',
      '"dependencies":\n  a: any\n',
    ]) {
      expect(
        () => PubspecText(text).having('dependencies', 'b', 'any'),
        throwsA(isA<PackageFailure>()),
        reason: text,
      );
    }
  });
}
