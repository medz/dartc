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
  /// The directory of the package that [directory] is in, if there is one.
  static String? packageAround(String directory) {
    var at = Directory(directory).absolute;
    while (!File('${at.path}/pubspec.yaml').existsSync()) {
      if (at.parent.path == at.path) return null;
      at = at.parent;
    }
    return joined('.', at.path);
  }

  /// The one that the package in [own] is in, whose `pubspec.yaml` is, or is
  /// about to be, [text].
  factory around(String own, String text) {
    Pubspec read(String directory, Own source) =>
        .at(directory, source, text: directory == own ? text : null);
    var root = own;
    while (read(root, const Own('.')).isMember) {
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
      final pubspec = read(joined(root, path), Own(path));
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

  /// The packages that those of the user name.
  late final Set<String> named = {
    for (final Member(:pubspec) in members)
      for (final need in [...pubspec.needs, ...pubspec.devNeeds])
        need.package.name,
  };

  /// What all take in place of a package.
  late final Map<String, Need> overrides = _overridesOf(members);

  static Map<String, Need> _overridesOf(List<Member> members) {
    final all = <String, Need>{};
    for (final Member(:path, :pubspec) in members) {
      for (final need in pubspec.overrides) {
        final name = need.package.name;
        if (all.containsKey(name)) {
          throw PackageFailure(
            'Two packages here override $name, one of them in $path.',
          );
        }
        all[name] = need;
      }
    }
    return all;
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
