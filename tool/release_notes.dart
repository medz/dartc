/// Writes the text of the release page on GitHub for a version: its section of
/// CHANGELOG.md, how to install it, its downloads and who reported what it
/// fixes.
///
///     dart tool/release_notes.dart <version> <directory of the archives>
library;

import 'dart:io';

const _repository = 'https://github.com/medz/dartc';

/// The headings of a section of CHANGELOG.md, in their order.
const groups = [
  '⚠️ Breaking changes',
  '🌍 Platforms',
  '✨ New',
  '⚡ Speed',
  '📦 Size',
  '🧠 Memory',
  '🐛 Fixes',
  '🚧 Known issues',
];

const _targets = [
  ('🍎 macOS', 'Apple silicon', 'macos_arm64'),
  ('🍎 macOS', 'Intel', 'macos_x64'),
  ('🐧 Linux', 'x64', 'linux_x64'),
  ('🐧 Linux', 'ARM64', 'linux_arm64'),
  ('🪟 Windows', 'x64', 'windows_x64'),
  ('🪟 Windows', 'ARM64', 'windows_arm64'),
];

/// The archive of a target.
typedef Archive = ({int bytes, String sha256});

/// The heading and the text of the section of [version] in [changelog], with
/// the version before it where the heading links the comparison.
({String body, String? previous}) section(String changelog, String version) {
  final lines = changelog.split('\n');
  final start = lines.indexWhere((line) => line.startsWith('## [$version]'));
  if (start < 0) throw StateError('CHANGELOG.md has no section of $version');
  final end = lines.indexWhere((line) => line.startsWith('## '), start + 1);
  final body = lines
      .sublist(start + 1, end < 0 ? lines.length : end)
      .join('\n')
      .trim();
  if (body.isEmpty) throw StateError('CHANGELOG.md says nothing of $version');
  final compared = RegExp(r'/compare/v([^/)]+)\.\.\.').firstMatch(lines[start]);
  return (body: body, previous: compared?[1]);
}

/// The numbers of the issues and pull requests that [text] links.
List<int> references(String text) => {
  for (final link in RegExp(
    '$_repository/(?:issues|pull)/([0-9]+)',
  ).allMatches(text))
    int.parse(link[1]!),
}.toList()..sort();

/// The page of [version], whose section of the changelog is [body]. [thanks]
/// has a line for each person to thank.
String releaseNotes({
  required String version,
  required String body,
  required String? previous,
  required Map<String, Archive> archives,
  required List<String> thanks,
}) {
  final lines = body.split('\n');
  // The sentence that sums up the release stands apart.
  if (!lines.first.startsWith(RegExp('[#|<`-]'))) {
    lines.first = '> ${lines.first}';
  }
  final changes = lines
      .map((line) => line.startsWith('### ') ? line.substring(1) : line)
      .join('\n');
  final downloads = '$_repository/releases/download/v$version';
  final rows = [
    for (final (system, processor, target) in _targets)
      '| $system | $processor '
          '| [dartc-$target.tar.xz]($downloads/dartc-$target.tar.xz) '
          '| ${(archives[target]!.bytes / 1e6).toStringAsFixed(1)} MB '
          '| `${archives[target]!.sha256.substring(0, 12)}…` |',
  ];
  return [
    changes,
    '## 📥 Install',
    '```sh\n'
        'dart install dartc\n'
        'dart run dartc@$version hello.dart -o hello\n'
        '```',
    'Or without a Dart SDK: download the archive for your machine, extract '
        'it and put `dartc` on your `PATH`.',
    '<details>\n<summary>All downloads and checksums</summary>\n\n'
        '| System | Processor | Download | Size | SHA-256 |\n'
        '|---|---|---|---|---|\n'
        '${rows.join('\n')}\n\n'
        'Full checksums: [SHA256SUMS]($downloads/SHA256SUMS)\n\n'
        '</details>',
    if (thanks.isNotEmpty) '## 🙌 Thanks\n\n${thanks.join('\n')}',
    if (previous != null)
      '**Full changelog:** [v$previous...v$version]'
          '($_repository/compare/v$previous...v$version)',
    '',
  ].join('\n\n').trimRight();
}

/// A line for each person, other than the owner of the repository, who
/// reported an issue or wrote a pull request of [numbers].
Future<List<String>> _thanks(List<int> numbers) async {
  final reported = <String, List<int>>{}, written = <String, List<int>>{};
  for (final number in numbers) {
    final result = await Process.run('gh', [
      'api',
      'repos/medz/dartc/issues/$number',
      '--jq',
      r'"\(.user.login) \(.user.type) \(has("pull_request"))"',
    ]);
    if (result.exitCode != 0) {
      throw StateError('cannot read #$number: ${result.stderr}');
    }
    final [login, type, pull] = (result.stdout as String).trim().split(' ');
    if (login == 'medz' || type != 'User') continue;
    final of = pull == 'true' ? written : reported;
    (of[login] ??= []).add(number);
  }
  String line(String login, String what, List<int> numbers) {
    final links = [for (final n in numbers) '[#$n]($_repository/issues/$n)'];
    return '- [@$login](https://github.com/$login) for $what ${links.join(', ')}';
  }

  return [
    for (final MapEntry(:key, :value) in written.entries)
      line(key, 'writing', value),
    for (final MapEntry(:key, :value) in reported.entries)
      line(key, 'reporting', value),
  ];
}

Future<void> main(List<String> arguments) async {
  final [version, directory] = arguments;
  final (:body, :previous) = section(
    File('CHANGELOG.md').readAsStringSync(),
    version,
  );
  final sums = {
    for (final line in File('$directory/SHA256SUMS').readAsLinesSync())
      line.split(' ').last.replaceFirst('*', ''): line.split(' ').first,
  };
  stdout.writeln(
    releaseNotes(
      version: version,
      body: body,
      previous: previous,
      archives: {
        for (final (_, _, target) in _targets)
          target: (
            bytes: File('$directory/dartc-$target.tar.xz').lengthSync(),
            sha256: sums['dartc-$target.tar.xz']!,
          ),
      },
      thanks: await _thanks(references(body)),
    ),
  );
}
