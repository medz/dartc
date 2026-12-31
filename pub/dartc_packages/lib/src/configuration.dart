import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;

import 'pubspec.dart';
import 'workspace.dart';

/// A package that is in [directory].
final class Placed(
  final Source source,
  final Pubspec pubspec,
  final String directory,
);

/// Tells in `.dart_tool` of [workspace] where its packages and [others] are, as
/// `pub` does.
/// [Format](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.8/language-versioning/package-config-file-v2.md#L60-L67)
void writeConfiguration(
  Workspace workspace,
  List<Placed> others,
  String cache,
) {
  final own = [
    for (final Member(:path, :pubspec) in workspace.members)
      Placed(Own(path), pubspec, path),
  ];
  final all = [...own, ...others]
    ..sort((a, b) => a.pubspec.name.compareTo(b.pubspec.name));
  List<String> names(List<Need> needs) =>
      {for (final need in needs) need.package.name}.toList()..sort();
  _write(workspace.root, 'package_graph.json', {
    'roots': [
      for (final Placed(:pubspec, :source) in all)
        if (source is Own) pubspec.name,
    ],
    'packages': [
      for (final Placed(:pubspec, :source) in all)
        {
          'name': pubspec.name,
          'version': '${pubspec.version}',
          'dependencies': names(pubspec.needs),
          if (source is Own) 'devDependencies': names(pubspec.devNeeds),
        },
    ],
    'configVersion': 1,
  });
  for (final Member(:path) in workspace.members.skip(1)) {
    final back = [for (final _ in path.split('/')) '..'].join('/');
    _write('${workspace.root}/$path', 'pub/workspace_ref.json', {
      'workspaceRoot': '../../$back',
    });
    // What it had when it was no member would count before that of the root.
    for (final name in const ['package_config.json', 'package_graph.json']) {
      final old = File('${workspace.root}/$path/.dart_tool/$name');
      if (old.existsSync()) old.deleteSync();
    }
  }
  // Last, since it shows that the others are there.
  _write(workspace.root, 'package_config.json', {
    'configVersion': 2,
    'packages': [
      for (final Placed(:pubspec, :source, :directory) in all)
        {
          'name': pubspec.name,
          'rootUri': switch (source) {
            Own(:final path) || Local(:final path, isRelative: true) =>
              '${Uri(path: joined('..', path))}',
            _ => _uriOf(directory),
          },
          'packageUri': 'lib/',
          'languageVersion': pubspec.language,
        },
    ],
    'generator': 'dartc',
    'pubCache': _uriOf(cache),
  });
  _writeRecord(workspace, others);
}

/// Whether `.dart_tool` tells where the packages are that a program in
/// [directory] needs, as far as the times of files show. It is so where no
/// package is, and for Flutter, whose packages only its own tool knows.
bool isConfigured(String directory) {
  final own = Workspace.packageAround(directory);
  if (own == null) return true;
  var root = own;
  File configuration;
  while (!(configuration = File(
    '$root/.dart_tool/package_config.json',
  )).existsSync()) {
    final above = Directory(root).parent.path;
    if (above == root) return false;
    root = above;
  }
  final written = configuration.lastModifiedSync();
  final record = File('$root/$_record');
  if (record.existsSync()) {
    final recorded = record.lastModifiedSync();
    if (!recorded.isBefore(written)) {
      final files = record.readAsStringSync().split('\n');
      if (files.contains('$own/pubspec.yaml')) {
        return files.every((file) => _isAsOf(recorded, file));
      }
    }
  }
  // Another tool wrote it.
  final isFresh =
      _isAsOf(written, '$own/pubspec.yaml') &&
      (_isAsOf(written, '$root/pubspec.lock') ||
          !File('$root/pubspec.lock').existsSync());
  if (isFresh && root == own) return true;
  final text = configuration.readAsStringSync();
  return text.contains('"flutterRoot"') ||
      isFresh && text.contains('"../${own.substring(root.length + 1)}');
}

/// Whether [file] is there and did not change after [time], or is not there if
/// a `!` precedes it.
bool _isAsOf(DateTime time, String file) {
  if (file.startsWith('!')) return !File(file.substring(1)).existsSync();
  final FileStat(:type, :modified) = FileStat.statSync(file);
  return type != .notFound && !modified.isAfter(time);
}

/// The files that decide which packages there are, on a line each.
const _record = '.dart_tool/dartc/packages';

/// Writes which files decided about [workspace] and [others].
void _writeRecord(Workspace workspace, List<Placed> others) {
  final root = workspace.root, files = ['$root/pubspec.lock'];
  for (final Member(:path, :pubspec) in workspace.members) {
    final place = joined(root, path);
    final overrides = '$place/pubspec_overrides.yaml';
    files
      ..add('$place/pubspec.yaml')
      ..add(File(overrides).existsSync() ? overrides : '!$overrides');
    for (final pattern in pubspec.workspace) {
      // A directory changes with what is in it.
      if (pattern.endsWith('/*')) files.add(joined(place, '$pattern/..'));
    }
  }
  // The cache never changes, and is there or not as a whole.
  final cached = others.indexWhere((it) => it.source is! Local);
  for (final (i, Placed(:source, :directory)) in others.indexed) {
    if (source is Local || i == cached) files.add('$directory/pubspec.yaml');
  }
  File('$root/$_record')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(files.join('\n'));
}

/// The file URI of the directory [path], without a slash at its end.
String _uriOf(String path) {
  final uri = '${Uri.directory(path)}';
  return uri.substring(0, uri.length - 1);
}

/// Writes [json] below `.dart_tool` of [directory].
void _write(String directory, String name, Object json) {
  const encoder = JsonEncoder.withIndent('  ');
  final text = '${encoder.convert(json)}\n';
  final file = File('$directory/.dart_tool/$name');
  file.parent.createSync(recursive: true);
  replace(file, text);
}

/// Writes [text] to [file], if that is news. Who reads it meanwhile finds all of
/// it or what was there.
void replace(File file, String text) {
  if (file.existsSync() && file.readAsStringSync() == text) return;
  publish(stagedFor(file.path)..writeAsStringSync(text), file.path);
}

/// Calls [staged] by the name [path], in place of a file there.
void publish(File staged, String path) {
  if (Platform.isWindows) return _publishOnWindows(staged, path);
  staged.renameSync(path);
}

/// As [publish], on a system that refuses it for the moment in which another
/// does so too or reads that file.
void _publishOnWindows(File staged, String path) {
  const isRefused = 5, isShared = 32;
  for (var tries = 50; ; tries--) {
    try {
      staged.renameSync(path);
      return;
    } on FileSystemException catch (error) {
      final code = error.osError?.errorCode;
      if (tries == 1 || code != isRefused && code != isShared) rethrow;
    }
    sleep(const Duration(milliseconds: 10));
  }
}

/// The file that becomes [path] once it is complete. Several isolates of a
/// process can write the same one, and each has a file of its own.
File stagedFor(String path) =>
    File('$path.tmp-$pid-${Random().nextInt(1 << 32)}');
