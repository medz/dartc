import 'dart:convert';
import 'dart:io';

import 'package:dartc_assets/dartc_assets.dart';

/// The packages that pub resolved for a program, as
/// `.dart_tool/package_config.json` and `.dart_tool/package_graph.json` tell.
final class Packages(
  /// The package configuration file.
  final File config,

  /// The root directory of each package, by name.
  final Map<String, Uri> roots,

  /// The packages that each package depends on. The dev dependencies are only
  /// those of [app], and only for its tests.
  final Map<String, List<String>> dependencies,

  /// The version of `package:hooks`, or null if the graph tells none. No other
  /// package needs one.
  final String? hooksVersion,

  /// What the configuration tells of each package.
  final Map<String, Object> configured,

  /// The package that holds the program.
  final String app,
) {
  /// The directory that holds `.dart_tool`.
  Uri get workspace => config.parent.parent.uri;

  /// What the configuration tells of the packages that hold [files]. As long as
  /// it stays the same, so do the files that their imports name.
  Map<String, Object> holding(Iterable<String> files) => {
    for (final MapEntry(key: name, value: root) in roots.entries)
      if (root.toFilePath() case final directory
          when files.any((file) => file.startsWith(directory)))
        name: configured[name]!,
  };

  /// The packages that [package] reaches, itself last, each after those it
  /// depends on.
  List<String> reachedFrom(String package) {
    final order = <String>[], seen = <String>{};
    void visit(String name) {
      if (!seen.add(name)) return;
      dependencies[name]!.forEach(visit);
      order.add(name);
    }

    visit(package);
    return order;
  }
}

/// The packages of the program at [program] by the [configuration] file or else
/// the nearest around it, or null if it is in none. Tests
/// also have the dev dependencies. Adds to [files] those that it looks for, even
/// if it fails.
///
/// Throws [AssetFailure] if a `pubspec.yaml` above it is not resolved.
Packages? packagesOf(
  String program,
  String? configuration, {
  bool isTest = false,
  Set<String>? files,
}) {
  final ofProgram = File(program).absolute.uri;
  var config = File(configuration ?? '');
  var hasPubspec = false;
  for (var at = ofProgram.resolve('.'); ; at = at.resolve('..')) {
    if (configuration == null) {
      config = File.fromUri(at.resolve('.dart_tool/package_config.json'));
    }
    final graph = File.fromUri(config.uri.resolve('package_graph.json'));
    files?.addAll([config.path, graph.path]);
    if (config.existsSync()) return _read(config, graph, ofProgram, isTest);
    hasPubspec |= File.fromUri(at.resolve('pubspec.yaml')).existsSync();
    if (at.path == '/') break;
  }
  if (hasPubspec) {
    throw AssetFailure('No .dart_tool/package_config.json; run dartc install.');
  }
  return null;
}

Packages? _read(File config, File graph, Uri program, bool isTest) {
  final json = jsonDecode(config.readAsStringSync()) as Map<String, Object?>;
  final roots = <String, Uri>{}, configured = <String, Object>{};
  for (final package
      in (json['packages'] as List).cast<Map<String, Object?>>()) {
    final name = package['name'] as String;
    final root = package['rootUri'] as String;
    configured[name] = package;
    roots[name] = config.uri.resolve(root.endsWith('/') ? root : '$root/');
  }
  // The innermost package whose directory holds the program.
  String? app;
  for (final MapEntry(key: name, value: root) in roots.entries) {
    if (program.path.startsWith(root.path) &&
        (app == null || root.path.length > roots[app]!.path.length)) {
      app = name;
    }
  }
  if (app == null) return null;
  final packages =
      ((jsonDecode(graph.readAsStringSync())
                  as Map<String, Object?>)['packages']
              as List)
          .cast<Map<String, Object?>>();
  return Packages(
    config,
    roots,
    {
      for (final package in packages)
        package['name'] as String: [
          ...package['dependencies'] as List,
          if (isTest && package['name'] == app)
            ...?package['devDependencies'] as List?,
        ].cast<String>(),
    },
    switch (packages
        .where((package) => package['name'] == 'hooks')
        .firstOrNull) {
      {'version': final String version} => version,
      _ => null,
    },
    configured,
    app,
  );
}
