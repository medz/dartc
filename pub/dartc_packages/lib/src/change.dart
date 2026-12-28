import 'dart:io';

import '../yaml.dart';
import 'configuration.dart';
import 'edit.dart';
import 'pubspec.dart';
import 'versions.dart';
import 'workspace.dart';

/// A package to add to a section of `pubspec.yaml`, with what that says about
/// it. One that is open gets the latest versions that fit.
typedef Addition = ({String section, String name, Object value, bool isOpen});

/// The package that [text] tells of, such as `dev:lints@^6.0.0`. Behind the `@`
/// is what `pubspec.yaml` says about it: versions, or `{path: ../lints}`.
/// [Descriptors](https://dart.dev/tools/pub/cmd/pub-add)
Addition additionOf(String text) {
  final at = text.indexOf('@');
  var name = at < 0 ? text : text.substring(0, at), section = _main;
  final said = at < 0 ? 'any' : text.substring(at + 1).trim();
  if (name.startsWith('dev:')) {
    name = name.substring(4);
    section = _dev;
  } else if (name.startsWith('override:')) {
    name = name.substring(9);
    section = _overrides;
  }
  if (said == '' || at < 0 && section == _overrides) {
    throw PackageFailure('Name the version or the source, as in $name@1.0.0.');
  }
  try {
    Package(name, const Own('.'));
    Object value = said;
    var isOpen = at < 0;
    if (said.startsWith('{')) {
      value = valueInYaml('of: $said', 'of')!;
      if (value case {'hosted': _?} when !value.containsKey('version')) {
        final open = said.substring(0, said.length - 1);
        value = valueInYaml('of: $open, version: any}', 'of')!;
        isOpen = true;
      }
    }
    return (section: section, name: name, value: value, isOpen: isOpen);
  } on FormatException catch (failure) {
    throw PackageFailure('$text: ${failure.message}.');
  }
}

const _main = 'dependencies', _dev = 'dev_dependencies';
const _overrides = 'dependency_overrides';

/// What to change before versions are found.
final class const Change({
  final List<Addition> added = const [],
  final List<String> removed = const [],

  /// The packages for which the lock file does not count, or null if it counts
  /// for all. An empty list stands for all packages.
  final List<String>? upgraded,

  /// Whether those can go beyond what the packages of the user allow, and
  /// change that.
  final bool goesBeyond = false,
}) {
  bool upgrades(String name) =>
      upgraded != null && (upgraded!.isEmpty || upgraded!.contains(name)) ||
      added.any((it) => it.name == name);

  /// What the [text] of a `pubspec.yaml` is before the versions are known.
  String asked(String text) {
    var made = PubspecText(text);
    for (final (:section, :name, :value, isOpen: _) in added) {
      final other = section == _main ? _dev : _main;
      if (section != _overrides && made.packagesIn(other).containsKey(name)) {
        throw PackageFailure(
          '$name is among the $other already. Remove it there first.',
        );
      }
      made = made.having(section, name, value);
    }
    for (final name in removed) {
      final before = made;
      for (final section in const [_main, _dev, _overrides]) {
        if (made.packagesIn(section).containsKey(name)) {
          made = made.without(section, name);
        }
      }
      if (made == before) {
        throw PackageFailure('pubspec.yaml does not name $name.');
      }
    }
    return made.text;
  }

  /// Writes to the `pubspec.yaml` files of [workspace] what it needs now that
  /// the [versions] are known. For the package in [own] that was [asked] so
  /// far. Tells [output] of what the user did not write.
  void write(
    Workspace workspace,
    String own,
    String asked,
    Map<String, Version> versions,
    StringSink output,
  ) {
    for (final name in upgraded ?? const <String>[]) {
      if (!versions.containsKey(name)) {
        throw PackageFailure('Nothing here needs $name.');
      }
    }
    // All are made before one is written, since one can fail.
    final files = <String, String>{}, told = StringBuffer();
    for (final Member(:path, :pubspec) in workspace.members) {
      final directory = joined(workspace.root, path), isOwn = directory == own;
      final file = '$directory/pubspec.yaml';
      var made = PubspecText(isOwn ? asked : File(file).readAsStringSync());
      void need(String section, String name) {
        // One of the user has none in the lock file.
        final version = versions[name];
        if (version == null) return;
        made = made.needing(section, name, '^$version');
        final from = path == '.' ? '' : '$path/';
        told.writeln('$name: ^$version in ${from}pubspec.yaml');
      }

      if (isOwn) {
        for (final (:section, :name, value: _, :isOpen) in added) {
          if (isOpen) need(section, name);
        }
      }
      if (goesBeyond) {
        for (final (package: Package(:name, :source), versions: allowed) in [
          ...pubspec.needs,
          ...pubspec.devNeeds,
        ]) {
          final version = versions[name];
          final isPassed =
              version != null &&
              source is Hosted &&
              upgrades(name) &&
              !allowed.contains(version) &&
              !workspace.overrides.containsKey(name);
          if (isPassed) {
            need(made.packagesIn(_main).containsKey(name) ? _main : _dev, name);
          }
        }
      }
      files[file] = made.text;
    }
    for (final MapEntry(:key, :value) in files.entries) {
      replace(File(key), value);
    }
    output.write(told);
  }
}
