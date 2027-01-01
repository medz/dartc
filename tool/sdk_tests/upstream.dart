/// The tests of the language and of the standard libraries in the repository of
/// the Dart SDK.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dartc_digest/dartc_digest.dart';

const _repository = 'https://dart.googlesource.com/sdk';

/// The directories that hold tests of what dartc has.
const areas = [
  'corelib',
  'language',
  'lib/async',
  'lib/collection',
  'lib/convert',
  'lib/isolate',
  'lib/math',
  'lib/typed_data',
  'standalone',
];

/// What the tests import.
const _packages = ['async_helper', 'expect', 'native_stack_traces', 'smith'];

/// One program to build and run. A file with `//#` lines holds several.
/// `name` is its path below `tests/`, and for one of several also its key.
/// `digest` is of all files that it consists of, and `skip` says why it is not
/// for dartc.
typedef UpstreamTest = ({
  String name,
  String path,
  String digest,
  String? skip,
  Map<String, String> environment,
  Set<String> outcomes,
});

/// The version of the latest stable release.
String latestRelease() {
  final versions = [
    for (final line in _git([
      'ls-remote',
      '--tags',
      '--refs',
      _repository,
    ]).split('\n'))
      if (_release.firstMatch(line) case final match?)
        (int.parse(match[1]!), int.parse(match[2]!), int.parse(match[3]!)),
  ];
  final (major, minor, patch) = versions.reduce(
    (a, b) => _compare(a, b) > 0 ? a : b,
  );
  return '$major.$minor.$patch';
}

final _release = RegExp(r'refs/tags/(\d+)\.(\d+)\.(\d+)$');

int _compare((int, int, int) a, (int, int, int) b) {
  if (a.$1 != b.$1) return a.$1 - b.$1;
  return a.$2 != b.$2 ? a.$2 - b.$2 : a.$3 - b.$3;
}

/// A checkout of the tests of [release] in [root], without the rest of the SDK.
final class Checkout(final String root, final String release) {
  late final String commit = _git(['rev-parse', 'HEAD'], root).trim();

  /// The names that Git has for the contents of the files, by path. They do not
  /// change with what the checkout changes in them.
  late final Map<String, String> _objects = {
    for (final line in _git([
      ...['ls-tree', '-r', '-z', '--format=%(objectname) %(path)', 'HEAD'],
      ...['tests', 'pkg'],
    ], root).split('\u0000'))
      if (line.split(' ') case [final object, final path]) path: object,
  };

  /// The packages of this repository and those that the tests import.
  String get packages => '$root/packages.json';

  /// Fetches the files. A checkout of the same ones is kept.
  void fetch() {
    final fetched = File('$root/fetched');
    final wanted = [release, ...areas, ..._packages].join('\n');
    if (fetched.existsSync() && fetched.readAsStringSync() == wanted) return;
    if (Directory(root).existsSync()) {
      Directory(root).deleteSync(recursive: true);
    }
    _git([
      'clone',
      '--quiet',
      '--depth=1',
      '--filter=blob:none',
      '--no-checkout',
      '--branch=$release',
      _repository,
      root,
    ]);
    _git([
      'sparse-checkout',
      'set',
      '--no-cone',
      for (final area in areas) '/tests/$area/',
      for (final package in _packages) '/pkg/$package/',
    ], root);
    _git(['checkout', '--quiet'], root);
    _writePackages();
    _renewKeys();
    fetched.writeAsStringSync(wanted);
  }

  void _writePackages() {
    final own = Directory.current.uri.resolve('.dart_tool/package_config.json');
    final config = jsonDecode(
      File.fromUri(own).readAsStringSync(),
    ) as Map<String, Object?>;
    final packages = [
      for (final package in config['packages']! as List)
        {
          ...package as Map<String, Object?>,
          'rootUri': '${own.resolve(package['rootUri']! as String)}',
        },
      for (final name in _packages)
        {
          'name': name,
          'rootUri': '${Directory('$root/pkg/$name').absolute.uri}',
          'packageUri': 'lib/',
          'languageVersion': release.substring(0, release.lastIndexOf('.')),
        },
    ];
    File(
      this.packages,
    ).writeAsStringSync(jsonEncode({'configVersion': 2, 'packages': packages}));
  }

  /// Encrypts the private keys anew with the same password. They use ciphers
  /// that the OpenSSL of current systems no longer reads.
  void _renewKeys() {
    const password = 'dartdart';
    const old = ['-provider', 'legacy', '-provider', 'default'];
    final directory = '$root/tests/standalone/io/certificates';
    for (final file in Directory(directory).listSync().whereType<File>()) {
      final path = file.path, plain = '$path.plain';
      if (path.endsWith('.pem')) {
        if (!file.readAsStringSync().contains('ENCRYPTED')) continue;
        _openssl(
          ['pkey', ...old, '-in', path, '-passin', 'pass:$password'],
          [
            ...['-aes256', '-passout', 'pass:$password', '-out', plain],
          ],
        );
      } else if (path.endsWith('.p12')) {
        final open = '$path.open';
        _openssl(
          ['pkcs12', ...old, '-in', path, '-passin', 'pass:$password'],
          ['-nodes', '-out', open],
        );
        final held = File(open).readAsStringSync();
        _openssl(
          ['pkcs12', '-export', '-in', open, '-out', plain],
          [
            if (!held.contains('PRIVATE KEY')) '-nokeys',
            if (!held.contains('BEGIN CERTIFICATE')) '-nocerts',
            ...['-passout', 'pass:$password'],
          ],
        );
        File(open).deleteSync();
      } else {
        continue;
      }
      File(plain).renameSync(path);
    }
  }

  void _openssl(List<String> command, List<String> rest) =>
      _run('openssl', [...command, ...rest]);

  /// All tests, by name.
  List<UpstreamTest> tests() {
    final found = <UpstreamTest>[];
    for (final area in areas) {
      for (final entry in Directory(
        '$root/tests/$area',
      ).listSync(recursive: true)) {
        if (entry is File && entry.path.endsWith('_test.dart')) {
          found.addAll(_read(entry.path));
        }
      }
    }
    return found..sort((a, b) => a.name.compareTo(b.name));
  }

  Iterable<UpstreamTest> _read(String path) sync* {
    final files = _files(path);
    final source = files[path]!;
    final digest = Sha256();
    for (final file in files.keys.toList()..sort()) {
      final name = file.substring(root.length + 1);
      digest.add(utf8.encode('$name ${_objects[name]}\n'));
    }
    final name = path.substring('$root/tests/'.length, path.length - 5);
    final test = (
      name: name,
      path: path,
      digest: hexOf(digest.close()).substring(0, 16),
      skip: _skip(source, [
        for (final MapEntry(:key, :value) in files.entries)
          if (key.startsWith('$root/tests/')) value,
      ]),
      environment: _environment(source),
      outcomes: {if (marksErrors(source)) 'compile-time error'},
    );
    if (!source.contains('//# ')) {
      yield test;
      return;
    }
    final variants = splitVariants(source);
    for (final MapEntry(:key, :value) in variants.entries) {
      final file = key.replaceAll(RegExp(r'\W'), '_');
      final variant = File('${path.substring(0, path.length - 5)}_$file.dart')
        ..writeAsStringSync(value.source);
      yield (
        name: '$name/$key',
        path: variant.path,
        digest: test.digest,
        skip: test.skip,
        environment: test.environment,
        outcomes: value.outcomes,
      );
    }
  }

  /// The text of the file at [path] and of the files of the SDK that it names,
  /// by path. The text of a file that is not Dart is empty.
  Map<String, String> _files(String path) {
    final found = <String, String>{};
    final pending = [path];
    while (pending.isNotEmpty) {
      final next = pending.removeLast();
      if (found.containsKey(next) || !File(next).existsSync()) continue;
      if (!next.endsWith('.dart')) {
        found[next] = '';
        continue;
      }
      final source = found[next] = utf8.decode(
        File(next).readAsBytesSync(),
        allowMalformed: true,
      );
      for (final name in [
        for (final match in _names.allMatches(source)) match[1]!,
        ...otherResources(source),
      ]) {
        if (_packageName.firstMatch(name) case final package?) {
          pending.add('$root/pkg/${package[1]}/lib/${package[2]}');
        } else if (Uri.tryParse(name) case final uri? when !uri.hasScheme) {
          pending.add(File(next).parent.uri.resolveUri(uri).toFilePath());
        }
      }
    }
    return found;
  }
}

/// What a test may read: other libraries, and data that it names.
final _names = RegExp(r'''['"]([\w:./-]+\.\w+)['"]''');
final _packageName = RegExp(r'^package:(\w+)/(.*)$');

/// The files that the comments of [source] list.
Iterable<String> otherResources(String source) sync* {
  final lines = RegExp(r'^// OtherResources=(.*)$', multiLine: true);
  for (final line in lines.allMatches(source)) {
    yield* line[1]!.trim().split(RegExp(r'\s+'));
  }
}

/// The programs that [source] holds. A line that ends in `//# key: outcome`
/// belongs to the program of its key, and all other lines to each of them.
Map<String, ({String source, Set<String> outcomes})> splitVariants(
  String source,
) {
  final lines = source.split('\n');
  final marks = [for (final line in lines) _mark.firstMatch(line)];
  final outcomes = <String, Set<String>>{'none': {}};
  for (final mark in marks.nonNulls) {
    outcomes.putIfAbsent(mark[1]!.trim(), () => {}).addAll([
      for (final outcome in mark[2]!.split(','))
        if (outcome.trim() != 'continued') outcome.trim(),
    ]);
  }
  return {
    for (final MapEntry(:key, :value) in outcomes.entries)
      key: (
        source: [
          for (final (i, line) in lines.indexed)
            if (marks[i] case final mark? when mark[1]!.trim() != key)
              ''
            else
              line,
        ].join('\n'),
        outcomes: value,
      ),
  };
}

final _mark = RegExp(r'//# *([^:]+):(.*)$');

/// The definitions that the comments of a test ask for, and the name of the
/// configuration of the SDK that comes closest to dartc.
Map<String, String> _environment(String source) => {
  'test_runner.configuration': 'vm-aot-linux-release-x64',
  for (final line in RegExp(
    r'^// (?:SharedOptions|DartOptions|VMOptions)=(.*)$',
    multiLine: true,
  ).allMatches(source))
    for (final definition in RegExp(r'-D([^=\s]+)=(\S*)').allMatches(line[1]!))
      definition[1]!: definition[2]!,
};

/// Whether [source] marks an error, which a warning is not.
bool marksErrors(String source) => RegExp(
  r'^\s*// \[(cfe\]|analyzer\] (?!STATIC_WARNING))',
  multiLine: true,
).hasMatch(source);

/// The experiments of the SDK that no accepted specification describes.
final _unadopted = RegExp(
  '--enable-experiment=(anonymous-methods|const-functions|single-combinators'
  '|this-promotion|variance)',
);

/// Why the test with this [source], and with the libraries of its own among
/// [all], is not for dartc. A program that starts itself as if it were the command of the
/// SDK would never stop doing so.
String? _skip(String source, Iterable<String> all) {
  if (RegExp(r'''['"]dart:(mirrors|html|js|_js|web|_internal|_vm|ui)''')
      .hasMatch(source)) {
    return 'imports a library that dartc leaves out';
  }
  if (_unadopted.hasMatch(source)) {
    return 'needs a feature that the language has not adopted';
  }
  if (RegExp('^// Packages=', multiLine: true).hasMatch(source)) {
    return 'needs a package configuration of its own';
  }
  final starts = RegExp(
    r'Platform\s*\.\s*(executable|resolvedExecutable)'
    r'|process_test_util|\bdartExecutable\b',
  );
  if (all.any(starts.hasMatch)) return 'starts the command of the SDK';
  return null;
}

String _git(List<String> arguments, [String? directory]) =>
    _run('git', arguments, directory);

String _run(String command, List<String> arguments, [String? directory]) {
  final result = Process.runSync(
    command,
    arguments,
    workingDirectory: directory,
  );
  if (result.exitCode != 0) {
    throw ProcessException(
      command,
      arguments,
      '${result.stderr}',
      result.exitCode,
    );
  }
  return result.stdout as String;
}
