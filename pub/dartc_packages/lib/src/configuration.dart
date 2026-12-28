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
