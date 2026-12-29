import 'dart:io';

import 'configuration.dart';
import 'edit.dart';
import 'git.dart';
import 'pubspec.dart';
import 'versions.dart';
import 'workspace.dart';

/// A package to add to `pubspec.yaml`, with what that says about it. One that
/// is open gets the latest versions that fit.
typedef Addition = ({String name, Object value, bool isOpen});

const _main = 'dependencies', _dev = 'dev_dependencies';

/// What to change before versions are found.
final class const Change({
  /// Packages to add: a name, with versions behind an `@` or without, or the
  /// path of a directory, or the address of a Git repository, with a commit,
  /// branch or tag behind a `#` or without.
  final List<String> added = const [],

  /// Whether those are only for the work on the package.
  final bool isDev = false,
  final List<String> removed = const [],

  /// The packages for which the lock file does not count, or null if it counts
  /// for all. An empty list stands for all packages.
  final List<String>? updated,

  /// Whether those can go beyond what the packages of the user allow, and
  /// change that.
  final bool goesBeyond = false,
}) {
  bool updates(String name) =>
      updated != null && (updated!.isEmpty || updated!.contains(name));

  /// What [added] tells, for the package in [own]. Paths start at [directory].
  /// Repositories go to [cache].
  Future<List<Addition>> additions(
    String own,
    String directory,
    String cache,
  ) async {
    final all = <Addition>[];
    for (final text in added) {
      final isPlace =
          text.startsWith('.') ||
          text.contains('/') ||
          Platform.isWindows && text.contains(r'\');
      if (!isPlace) {
        all.add(_named(text));
        continue;
      }
      final Source source;
      String place;
      final Object value;
      if (text.contains(':') &&
          !Directory(joined(directory, text)).existsSync()) {
        final hash = text.indexOf('#');
        final url = hash < 0 ? text : text.substring(0, hash);
        final ref = hash < 0 ? 'HEAD' : text.substring(hash + 1);
        if (ref.startsWith('-')) throw PackageFailure('$text has no commit.');
        final git = source = Git(url, ref: ref, path: '.');
        (commit: _, directory: place) = await Repositories(
          cache,
          own,
        ).checkOut(git);
        value = {
          'git': hash < 0 ? url : {'url': url, 'ref': ref},
        };
      } else {
        source = const Own('.');
        place = joined(directory, text);
        value = {
          'path': joined('.', text) == place ? place : _between(own, place),
        };
      }
      all.add((
        name: Pubspec.at(place, source).name,
        value: value,
        isOpen: false,
      ));
    }
    return all;
  }

  /// What [text] tells that names a package.
  static Addition _named(String text) {
    final at = text.indexOf('@');
    final name = at < 0 ? text : text.substring(0, at);
    final versions = at < 0 ? 'any' : text.substring(at + 1).trim();
    try {
      Package(name, const Own('.'));
      if (versions == '') throw FormatException('No version', text);
      Versions.parse(versions);
    } on FormatException {
      throw PackageFailure('$text is no package. See "dartc add --help".');
    }
    return (name: name, value: versions, isOpen: at < 0);
  }

  /// The path from the directory [from] to [to], if both are absolute.
  static String _between(String from, String to) {
    final start = from.split('/'), end = to.split('/');
    var same = 0;
    while (same < start.length &&
        same < end.length &&
        start[same] == end[same]) {
      same++;
    }
    // Windows has more than one place to start.
    return same == 0
        ? to
        : joined('.${'/..' * (start.length - same)}', end.skip(same).join('/'));
  }

  /// What the [text] of a `pubspec.yaml` is with [additions], before the
  /// versions are known.
  String asked(String text, List<Addition> additions) {
    final (section, other) = isDev ? (_dev, _main) : (_main, _dev);
    var made = PubspecText(text);
    for (final (:name, :value, isOpen: _) in additions) {
      final old =
          made.packagesIn(section)[name] ?? made.packagesIn(other)[name];
      made = _without(made, other, name).having(section, name, switch (old) {
        // The server stays that the user wrote.
        {'hosted': final server?} when value is String => {
          'hosted': server,
          'version': value,
        },
        _ => value,
      });
    }
    for (final name in removed) {
      final before = made;
      made = _without(_without(made, _main, name), _dev, name);
      if (made == before) {
        throw PackageFailure('pubspec.yaml does not name $name.');
      }
    }
    return made.text;
  }

  /// The packages that the [text] of a `pubspec.yaml` names where this adds.
  Map<Object?, Object?> namedIn(String text) =>
      PubspecText(text).packagesIn(isDev ? _dev : _main);

  static PubspecText _without(PubspecText text, String section, String name) =>
      text.packagesIn(section).containsKey(name)
      ? text.without(section, name)
      : text;

  /// Writes to the `pubspec.yaml` files of [workspace] what it needs now that
  /// the [versions] are known. For the package in [own] that was [asked] so
  /// far, with [additions].
  void write(
    Workspace workspace,
    String own,
    String asked,
    List<Addition> additions,
    Map<String, Version> versions,
  ) {
    for (final name in updated ?? const <String>[]) {
      if (!versions.containsKey(name)) {
        throw PackageFailure('Nothing here needs $name.');
      }
    }
    // Then another program can write them meanwhile.
    if (additions.isEmpty && removed.isEmpty && !goesBeyond) return;
    // All are made before one is written, since one can fail.
    final files = <String, String>{};
    for (final Member(:path, :pubspec) in workspace.members) {
      final directory = joined(workspace.root, path), isOwn = directory == own;
      final file = '$directory/pubspec.yaml';
      var made = PubspecText(isOwn ? asked : File(file).readAsStringSync());
      void need(String section, String name) {
        // One of the user has none in the lock file.
        final version = versions[name];
        if (version == null) return;
        made = made.needing(section, name, '^$version');
      }

      if (isOwn) {
        for (final (:name, value: _, :isOpen) in additions) {
          if (isOpen) need(isDev ? _dev : _main, name);
        }
      }
      if (goesBeyond) {
        for (final (section, needs) in [
          (_main, pubspec.needs),
          (_dev, pubspec.devNeeds),
        ]) {
          for (final (package: Package(:name, :source), versions: allowed)
              in needs) {
            final version = versions[name];
            if (version != null &&
                source is Hosted &&
                updates(name) &&
                !allowed.contains(version) &&
                !workspace.overrides.containsKey(name)) {
              need(section, name);
            }
          }
        }
      }
      files[file] = made.text;
    }
    for (final MapEntry(:key, :value) in files.entries) {
      replace(File(key), value);
    }
  }
}
