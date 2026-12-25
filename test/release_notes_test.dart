/// Tests the text that tool/release_notes.dart writes for a release.
library;

import 'dart:io';

import 'package:test/test.dart';

import '../tool/release_notes.dart';

const _changelog = '''
## Unreleased

- Not yet.

## [1.2.0](https://github.com/medz/dartc/compare/v1.1.0...v1.2.0) — 2027-01-01

Two fixes.

### 🐛 Fixes

- **One.** ([#7](https://github.com/medz/dartc/issues/7))
- **Two.** ([#5](https://github.com/medz/dartc/pull/5), again [#7](https://github.com/medz/dartc/issues/7))

## [1.1.0](https://github.com/medz/dartc/compare/v1.0.0...v1.1.0) — 2026-12-30

- Before.
''';

void main() {
  test('takes the section of one version', () {
    final (:body, :previous) = section(_changelog, '1.2.0');
    expect(previous, '1.1.0');
    expect(body, startsWith('Two fixes.'));
    expect(body, isNot(contains('Before.')));
    expect(references(body), [5, 7]);
    expect(() => section(_changelog, '1.3.0'), throwsStateError);
  });

  test('writes the page of a release', () {
    final (:body, :previous) = section(_changelog, '1.2.0');
    final notes = releaseNotes(
      version: '1.2.0',
      body: body,
      previous: previous,
      archives: {
        for (final target in [
          for (final system in ['macos', 'linux', 'windows'])
            for (final processor in ['arm64', 'x64']) '${system}_$processor',
        ])
          target: (bytes: 4300000, sha256: 'ab' * 32),
      },
      thanks: const [],
    );
    expect(notes, startsWith('> Two fixes.\n\n## 🐛 Fixes\n'));
    expect(
      notes,
      contains('/download/v1.2.0/dartc-linux_x64.tar.xz) | 4.3 MB'),
    );
    expect(notes, isNot(contains('Thanks')));
    expect(notes, endsWith('/compare/v1.1.0...v1.2.0)'));
  });

  test('the newest changes are under the groups of CONTRIBUTING.md', () {
    final changelog = File('CHANGELOG.md').readAsStringSync();
    final newest = changelog.split(RegExp('^## ', multiLine: true))[1];
    final groups = RegExp(
      r'^ *`### ([^`]+)`|[ ,d]`### ([^`]+)`',
      multiLine: true,
    ).allMatches(File('CONTRIBUTING.md').readAsStringSync());
    final known = [for (final group in groups) group[1] ?? group[2]!];
    final used = [
      for (final heading in RegExp(
        r'^### (.*)$',
        multiLine: true,
      ).allMatches(newest))
        heading[1]!,
    ];
    expect(used, known.where(used.contains));
  });
}
