import 'dart:io';

import 'pubspec.dart';

/// A package that the user works on, at a path from the root.
typedef Member = ({String path, Pubspec pubspec});

/// The packages that share their versions: the root and those that it names.
/// [Workspaces](https://dart.dev/tools/pub/workspaces)
final class Workspace._(
  /// The absolute path of the root.
  final String root,

  /// All of them, the root first.
  final List<Member> members,
) {
  /// The one that the package around [directory] is in.
  factory around(String directory) {
    var at = Directory(directory).absolute;
    while (!File('${at.path}/pubspec.yaml').existsSync()) {
      if (at.parent.path == at.path) {
        throw PackageFailure('There is no pubspec.yaml here or above.');
      }
      at = at.parent;
    }
    final own = joined('.', at.path);
    var root = own;
    while (Pubspec.at(root, const Own('.')).isMember) {
      do {
        final above = Directory(root).parent.path;
        if (above == root) {
          throw PackageFailure('No workspace above $own has this package.');
        }
        root = above;
      } while (!File('$root/pubspec.yaml').existsSync());
    }
    final members = <Member>[], paths = <String>{};
    void add(String path) {
      if (!paths.add(path)) {
        throw PackageFailure('The workspace in $root names $path twice.');
      }
      final pubspec = Pubspec.at(joined(root, path), Own(path));
      // This writes to its directory, so both have to say so.
      if (path != '.' && (leadsOut(path) || !pubspec.isMember)) {
        throw PackageFailure(
          'A workspace has packages below it with "resolution: workspace", '
          'and $path is none.',
        );
      }
      members.add((path: path, pubspec: pubspec));
      for (final pattern in pubspec.workspace) {
        for (final below in _directoriesOf(root, joined(path, pattern))) {
          add(below);
        }
      }
    }

    add('.');
    if (!members.any((member) => joined(root, member.path) == own)) {
      throw PackageFailure('The workspace in $root does not name $own.');
    }
    final names = <String>{};
    for (final Member(:path, pubspec: Pubspec(:name)) in members) {
      if (!names.add(name)) {
        throw PackageFailure('Two packages here are named $name, as in $path.');
      }
    }
    return ._(root, members);
  }

  /// The directories that [pattern] names, which can end with `/*`.
  static List<String> _directoriesOf(String root, String pattern) {
    final star = pattern.indexOf('*');
    if (star < 0) return [pattern];
    if (star != pattern.length - 1 || !pattern.endsWith('/*')) {
      throw PackageFailure('Not supported yet in workspace: $pattern');
    }
    final parent = pattern.substring(0, pattern.length - 2);
    return [
      for (final entry in Directory(joined(root, parent)).listSync())
        if (File('${entry.path}/pubspec.yaml').existsSync())
          '$parent/${entry.uri.pathSegments.lastWhere((part) => part != '')}',
    ]..sort();
  }
}
