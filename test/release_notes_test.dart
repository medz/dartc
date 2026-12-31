/// Tests the text that tool/release_notes.dart writes for a release.
library;

import 'package:test/test.dart';

import '../tool/release_notes.dart';

const _changelog = '''
## [1.2.0](https://github.com/medz/dartc/compare/v1.1.0...v1.2.0) — 2027-01-01

Two fixes.

### 🐛 Fixes

- **One.** ([#7](https://github.com/medz/dartc/issues/7))
- **Two.** ([#5](https://github.com/medz/dartc/pull/5), again [#7](https://github.com/medz/dartc/issues/7))

## [1.1.0](https://github.com/medz/dartc/compare/v1.0.0...v1.1.0) — 2026-12-30

- Before.
''';

final _archives = <String, Archive>{
  for (final system in ['macos', 'linux', 'windows'])
    for (final processor in ['arm64', 'x64'])
      '${system}_$processor': (bytes: 4300000, sha256: 'ab' * 32),
};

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
      archives: _archives,
      thanks: const [],
    );
    expect(notes, startsWith('> Two fixes.\n\n## 📥 Install\n'));
    expect(notes, contains('</details>\n\n## 🐛 Fixes\n'));
    expect(
      notes,
      contains('/download/v1.2.0/dartc-linux_x64.tar.xz) | 4.3 MB'),
    );
    expect(notes, contains('/download/v1.2.0/libdartc-linux_x64.tar.xz)'));
    expect(notes, contains('/main/install.sh | sh -s v1.2.0\n'));
    expect(notes, contains(r'iex "& {$(irm '));
    expect(notes, isNot(contains('Thanks')));
    expect(notes, endsWith('/compare/v1.1.0...v1.2.0)'));
  });

  test('writes the page of a nightly build', () {
    final notes = nightlyNotes(
      tag: 'nightly-20270102-1234567',
      commit: '1234567${'0' * 33}',
      released: '1.2.0',
      unreleased: '- Not yet.',
      archives: _archives,
    );
    expect(notes, contains('What is new since v1.2.0'));
    expect(notes, contains('- Not yet.'));
    expect(notes, contains('/download/nightly-20270102-1234567/SHA256SUMS'));
    // A nightly build does not publish the libraries.
    expect(notes, isNot(contains('libdartc')));
  });

  test('gathers the changes of several files by group', () {
    final gathered = gather([
      '### 🐛 Fixes\r\n\r\n- **One.**\r\n',
      '### ✨ New\n\n- **Two.**\n\n### 🐛 Fixes\n\n- **Three.**\n',
    ]);
    expect(
      gathered,
      '### ✨ New\n\n- **Two.**\n\n### 🐛 Fixes\n\n- **One.**\n- **Three.**',
    );
    expect(() => gather(['### Other\n\n- One.\n']), throwsStateError);
    expect(() => gather(['- One.\n']), throwsStateError);
    final changelog = withSection(
      _changelog,
      version: '1.3.0',
      date: '2027-02-01',
      body: gathered,
    );
    expect(section(changelog, '1.3.0'), (body: gathered, previous: '1.2.0'));
    expect(changelog, endsWith(_changelog));
  });

  test('the changes since the last release are items of known groups', () {
    for (final file in changes) {
      final lines = gather([file.readAsStringSync()]).split('\n');
      expect(
        lines.where((line) => line.isNotEmpty),
        everyElement(matches('^(### |- )')),
        reason: file.path,
      );
    }
  });
}
