import 'dart:convert';
import 'dart:io';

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
  // Written or not, it is newer than all that it is made of.
  File('${workspace.root}/.dart_tool/package_config.json')
      .setLastModifiedSync(DateTime.now());
  List<String> names(List<Need> needs) =>
      {for (final need in needs) need.package.name}.toList()..sort();
  _write(workspace.root, 'package_graph.json', {
    'roots': [for (final package in own) package.pubspec.name]..sort(),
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
  bool isNewer(String path) {
    final FileStat(:type, :modified) = FileStat.statSync(path);
    return type != .notFound && modified.isAfter(written);
  }

  final text = configuration.readAsStringSync();
  if (text.contains('"flutterRoot"')) return true;
  var isNamed = root == own, hasCached = false;
  const key = '"rootUri"';
  for (
    var at = text.indexOf(key);
    at >= 0;
    at = text.indexOf(key, at + key.length)
  ) {
    final start = text.indexOf('"', at + key.length) + 1;
    final isCached = text.startsWith('file:', start);
    // The cache never changes, and is there or not as a whole.
    if (isCached && hasCached) continue;
    hasCached |= isCached;
    final uri = text.substring(start, text.indexOf('"', start));
    final place = joined(
      '$root/.dart_tool',
      isCached ? Uri.parse(uri).toFilePath() : Uri.decodeComponent(uri),
    );
    if (place == own) isNamed = true;
    if (isNewer('$place/pubspec.yaml') || !Directory(place).existsSync()) {
      return false;
    }
  }
  return isNamed &&
      !isNewer('$root/pubspec.lock') &&
      !isNewer('$root/pubspec_overrides.yaml');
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
  File('${file.path}.$pid')
    ..writeAsStringSync(text)
    ..renameSync(file.path);
}
