/// Resolves the packages of this repository without a Dart SDK: `dartc` builds
/// this program, which imports none of them. In the root of a checkout, it
/// fetches the archives that pubspec.lock names with curl, checks them, unpacks
/// them below .dart_tool/packages, and writes what `dart pub get` does.
///
/// Usage: packages
library;

import 'dart:convert';
import 'dart:io';

const _store = '.dart_tool/packages';

Future<void> main() async {
  final fetched = _locked(File('pubspec.lock').readAsStringSync());
  Directory(_store).createSync(recursive: true);
  await _fetch(fetched);
  final root = Pubspec.at('.');
  final own = [
    root,
    for (final path in root.workspace)
      for (final directory in _directoriesOf(path))
        if (File('$directory/pubspec.yaml').existsSync()) Pubspec.at(directory),
  ];
  final others = [
    for (final archive in fetched) Pubspec.at('$_store/${archive.id}'),
  ];
  final packages = [...own, ...others];
  _write('package_config.json', {
    'configVersion': 2,
    'packages': [
      for (final package in packages)
        {
          'name': package.name,
          'rootUri': own.contains(package)
              ? '../${package.path}'
              : '${Directory(package.path).absolute.uri}',
          'packageUri': 'lib/',
          'languageVersion': package.language,
        },
    ],
    'generator': 'dartc',
    'pubCache': '${Directory(_store).absolute.uri}',
  });
  _write('package_graph.json', {
    'roots': [for (final package in own) package.name]..sort(),
    'packages': [
      for (final package in packages)
        {
          'name': package.name,
          'version': package.version,
          'dependencies': package.keysOf('dependencies'),
          if (own.contains(package))
            'devDependencies': package.keysOf('dev_dependencies'),
        },
    ],
    'configVersion': 1,
  });
  stdout.writeln('${fetched.length} packages are in $_store.');
}

/// The directories that [path] of a workspace names, which can end with `/*`.
List<String> _directoriesOf(String path) => !path.endsWith('/*')
    ? [path]
    : [
        for (final entry in Directory(
          path.substring(0, path.length - 2),
        ).listSync())
          entry.path,
      ];

void _write(String name, Object json) =>
    File('.dart_tool/$name').writeAsStringSync(jsonEncode(json));

/// The archive of a package that pubspec.lock names, and its digest.
final class Archive(
  final String name,
  final String version,
  final String digest,
) {
  String get id => '$name-$version';
  String get file => '$_store/$id.tar.gz';
}

List<Archive> _locked(String text) => [
  for (final entry in RegExp(
    r'^  (\w+):\n((?:    .*\n)+)',
    multiLine: true,
  ).allMatches(text))
    if (entry[2]! case final facts)
      _valueOf(facts, 'source') == 'hosted' &&
              _valueOf(facts, 'url') == 'https://pub.dev'
          ? Archive(
              entry[1]!,
              _valueOf(facts, 'version')!,
              _valueOf(facts, 'sha256')!,
            )
          : throw FormatException('expected a package of pub.dev', entry[1]),
];

/// The value of [key] in the lines [text], without the quotes that it can have.
String? _valueOf(String text, String key) => RegExp(
  '^ *$key: ["\']?([^"\'\n]*)["\']?\$',
  multiLine: true,
).firstMatch(text)?[1];

Future<void> _fetch(List<Archive> archives) async {
  final missing = [
    for (final archive in archives)
      if (!Directory('$_store/${archive.id}').existsSync()) archive,
  ];
  if (missing.isEmpty) return;
  await _run('curl', [
    ...['--fail', '--silent', '--show-error', '--location', '--parallel'],
    ...['--proto', '=https', '--retry', '3'],
    for (final Archive(:name, :version, :file) in missing) ...[
      ...['--output', file],
      'https://pub.dev/api/archives/$name-$version.tar.gz',
    ],
  ]);
  final digests = File('$_store/digests')
    ..writeAsStringSync(
      [for (final Archive(:digest, :file) in missing) '$digest  $file\n']
          .join(),
    );
  await _run('sha256sum', ['--check', '--quiet', digests.path]);
  await [for (final archive in missing) _unpack(archive)].wait;
}

/// Unpacks [archive] beside its place first, so that one which is there is
/// whole.
Future<void> _unpack(Archive archive) async {
  final partial = Directory('$_store/${archive.id}.partial');
  if (partial.existsSync()) partial.deleteSync(recursive: true);
  partial.createSync();
  await _run('tar', ['-xzf', archive.file, '-C', partial.path]);
  partial.renameSync('$_store/${archive.id}');
  File(archive.file).deleteSync();
}

Future<void> _run(String program, List<String> arguments) async {
  final result = await Process.run(program, arguments);
  if (result.exitCode != 0) {
    throw ProcessException(
      program,
      const [],
      '${result.stdout}${result.stderr}',
      result.exitCode,
    );
  }
}

/// What the pubspec.yaml in the directory [path] tells. It reads the lines of
/// such a file, not all of YAML.
final class Pubspec._(final String path, final String _text) {
  new at(String path)
    : this._(path, File('$path/pubspec.yaml').readAsStringSync());

  late final String name = _topOf('name')!;
  late final String version = _topOf('version') ?? '0.0.0';

  /// The language version: that of the oldest SDK it allows.
  late final String language = RegExp(
    r'^ +sdk: \D*(\d+\.\d+)',
    multiLine: true,
  ).firstMatch(_sectionOf('environment'))![1]!;

  late final List<String> workspace = [
    for (final line in RegExp(
      r'^ *- (\S+)',
      multiLine: true,
    ).allMatches(_sectionOf('workspace')))
      line[1]!,
  ];

  /// The names in the section [name], in order.
  List<String> keysOf(String name) {
    final keys = [
      for (final line in RegExp(
        r'^( +)(\w+):',
        multiLine: true,
      ).allMatches(_sectionOf(name)))
        (line[1]!.length, line[2]!),
    ];
    return [
      for (final (indent, key) in keys)
        if (indent == keys.first.$1) key,
    ]..sort();
  }

  String? _topOf(String key) => RegExp(
    '^$key: *["\']?([^"\'\\s]+)',
    multiLine: true,
  ).firstMatch(_text)?[1];

  /// The lines below [key] that are further in, with those that are empty.
  String _sectionOf(String key) =>
      RegExp(
        '^$key:.*\n((?:(?:[ #-].*)?\n)*)',
        multiLine: true,
      ).firstMatch('$_text\n')?[1] ??
      '';
}
