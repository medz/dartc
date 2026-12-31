/// Writes the text of the release page on GitHub for a version: its section of
/// CHANGELOG.md, how to install it, its downloads and who reported what it
/// fixes.
///
///     dart tool/release_notes.dart <version> <directory of the archives>
///
/// Or that of a nightly build of a commit, published under a tag:
///
///     dart tool/release_notes.dart <tag> <directory> --nightly=<commit>
///
/// Before a release, this moves the files of changes/ into a new section of
/// CHANGELOG.md:
///
///     dart tool/release_notes.dart --collect <version> <date>
library;

import 'dart:convert';
import 'dart:io';

const _repository = 'https://github.com/medz/dartc';

/// Where the install scripts are served from.
const _scripts = 'https://raw.githubusercontent.com/medz/dartc/main';

/// The headings of a section of CHANGELOG.md, in their order. A file of changes/
/// has some of them.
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

/// The files that tell what changed since the last release. Each pull request
/// adds its own, so that no two change the same lines.
List<File> get changes {
  final directory = Directory('changes');
  // A release leaves none, and Git keeps no empty directory.
  if (!directory.existsSync()) return [];
  return directory.listSync().whereType<File>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
}

/// What [texts] of changes say, one group after the other.
String gather(Iterable<String> texts) {
  final items = {for (final group in groups) group: <String>[]};
  for (final text in texts) {
    List<String>? group;
    // A checkout on Windows may end lines with CR LF.
    final lines = const LineSplitter().convert(text);
    for (final line in lines.where((line) => line.isNotEmpty)) {
      if (line.startsWith('### ')) {
        group = items[line.substring(4)];
        if (group == null) throw StateError('No group is named: $line');
      } else if (group == null) {
        throw StateError('No group is above: $line');
      } else {
        group.add(line);
      }
    }
  }
  return [
    for (final MapEntry(:key, :value) in items.entries)
      if (value.isNotEmpty) '### $key\n\n${value.join('\n')}',
  ].join('\n\n');
}

/// [changelog] with a section of [version], released on [date], that says
/// [body].
String withSection(
  String changelog, {
  required String version,
  required String date,
  required String body,
}) {
  final compare = '$_repository/compare/v${_released(changelog)}...v$version';
  return '## [$version]($compare) — $date\n\n$body\n\n$changelog';
}

/// The version of the newest section of [changelog].
String _released(String changelog) =>
    RegExp(r'^## \[([^\]]+)\]', multiLine: true).firstMatch(changelog)![1]!;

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
  // The sentence and the table of measurements come before how to install the
  // release, and the changes after it.
  var changed = lines.indexWhere((line) => line.startsWith(RegExp('###|- ')));
  if (changed < 0) changed = lines.length;
  final summary = lines.sublist(0, changed).join('\n').trim();
  final changes = lines
      .sublist(changed)
      .map((line) => line.startsWith('### ') ? line.substring(1) : line)
      .join('\n');
  return [
    if (summary.isNotEmpty) summary,
    '## 📥 Install',
    _script('v$version'),
    _folded(
      'With the Dart SDK',
      'Install the command:\n\n'
          '```sh\ndart install dartc\n```\n\n'
          'Or run this version once, without installing it:\n\n'
          '```sh\ndart run dartc@$version build hello.dart -o hello\n```',
    ),
    _downloads('v$version', archives, withLibraries: true),
    changes,
    if (thanks.isNotEmpty) '## 🙌 Thanks\n\n${thanks.join('\n')}',
    if (previous != null)
      '**Full changelog:** [v$previous...v$version]'
          '($_repository/compare/v$previous...v$version)',
    '',
  ].join('\n\n').trimRight();
}

/// [body], which a click on [summary] shows.
String _folded(String summary, String body) =>
    '<details>\n<summary>$summary</summary>\n\n$body\n\n</details>';

/// The lines that install the release named [tag] with the install scripts.
String _script(String tag) =>
    '**macOS and Linux**\n\n'
    '```sh\ncurl -fsSL $_scripts/install.sh | sh -s $tag\n```\n\n'
    '**Windows** (PowerShell)\n\n'
    '```powershell\niex "& {\$(irm $_scripts/install.ps1)} $tag"\n```';

/// The folded table of the archives of the release named [tag].
///
/// With [withLibraries], it has the compiler as a library too.
String _downloads(
  String tag,
  Map<String, Archive> archives, {
  bool withLibraries = false,
}) {
  final downloads = '$_repository/releases/download/$tag';
  final libraries = [
    for (final (system, processor, target) in _targets)
      if (withLibraries)
        '[$system $processor]($downloads/libdartc-$target.tar.xz)',
  ];
  final rows = [
    for (final (system, processor, target) in _targets)
      '| $system | $processor '
          '| [dartc-$target.tar.xz]($downloads/dartc-$target.tar.xz) '
          '| ${(archives[target]!.bytes / 1e6).toStringAsFixed(1)} MB '
          '| `${archives[target]!.sha256.substring(0, 12)}…` |',
  ];
  return _folded(
    'All downloads and checksums',
    '| System | Processor | Download | Size | SHA-256 |\n'
        '|---|---|---|---|---|\n'
        '${rows.join('\n')}\n\n'
        '${libraries.isEmpty ? '' : 'The compiler as a library for C: '
                  '${libraries.join(', ')}\n\n'}'
        'Full checksums: [SHA256SUMS]($downloads/SHA256SUMS)',
  );
}

/// The page of the nightly build named [tag] of [commit]. [unreleased] is what
/// changed since the version [released].
String nightlyNotes({
  required String tag,
  required String commit,
  required String released,
  required String unreleased,
  required Map<String, Archive> archives,
}) {
  return [
    '> 🌙 What `main` built at [${commit.substring(0, 7)}]'
        '($_repository/commit/$commit). It passed the checks of a release and '
        'is not one: it reports the version of the next release and is not on '
        'pub.dev.',
    '## 📥 Try it',
    _script(tag),
    _downloads(tag, archives),
    if (unreleased.isNotEmpty)
      _folded('🚀 What is new since v$released', unreleased),
    '**All commits:** [v$released...${commit.substring(0, 7)}]'
        '($_repository/compare/v$released...$commit)',
  ].join('\n\n');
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

Map<String, Archive> _archives(String directory) {
  final sums = {
    for (final line in File('$directory/SHA256SUMS').readAsLinesSync())
      line.split(' ').last.replaceFirst('*', ''): line.split(' ').first,
  };
  return {
    for (final (_, _, target) in _targets)
      target: (
        bytes: File('$directory/dartc-$target.tar.xz').lengthSync(),
        sha256: sums['dartc-$target.tar.xz']!,
      ),
  };
}

Future<void> main(List<String> arguments) async {
  final file = File('CHANGELOG.md');
  final changelog = file.readAsStringSync();
  final unreleased = gather(changes.map((file) => file.readAsStringSync()));
  if (arguments case ['--collect', final version, final date]) {
    file.writeAsStringSync(
      withSection(changelog, version: version, date: date, body: unreleased),
    );
    for (final file in changes) {
      file.deleteSync();
    }
    return;
  }
  final [name, directory, ...options] = arguments;
  final archives = _archives(directory);
  if (options case [final option] when option.startsWith('--nightly=')) {
    stdout.writeln(
      nightlyNotes(
        tag: name,
        commit: option.substring('--nightly='.length),
        released: _released(changelog),
        unreleased: unreleased,
        archives: archives,
      ),
    );
    return;
  }
  final (:body, :previous) = section(changelog, name);
  stdout.writeln(
    releaseNotes(
      version: name,
      body: body,
      previous: previous,
      archives: archives,
      thanks: await _thanks(references(body)),
    ),
  );
}
