import 'dart:convert';
import 'dart:io';

import 'package:dartc_syntax/dartc_syntax.dart';

/// A package that a program can import from. [root] and [libraries] end with a
/// slash.
final class Package(
  final String name,
  final Uri root,
  final Uri libraries,
  final LanguageVersion version,
) {
  static Package _read(Uri file, Map<Object?, Object?> json) {
    Uri directory(Uri from, String path) =>
        from.resolve(path.endsWith('/') ? path : '$path/');
    final root = directory(file, json['rootUri']! as String);
    final version = '${json['languageVersion'] ?? ''}'.split('.');
    return Package(
      json['name']! as String,
      root,
      directory(root, json['packageUri'] as String? ?? ''),
      switch ([for (final part in version) int.tryParse(part)]) {
        [final major?, final minor?] => .new(major, minor),
        _ => .latest,
      },
    );
  }
}

/// The packages that `package:` URIs name.
final class Packages(final List<Package> _all) {
  this {
    // A package can be in the directory of another one.
    _all.sort((a, b) => '${b.root}'.length - '${a.root}'.length);
  }

  late final _byName = {for (final package in _all) package.name: package};

  /// The packages of the configuration file at [path].
  /// [Format](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/accepted/2.8/language-versioning/package-config-file-v2.md#L60-L67)
  static Packages read(String path) {
    final file = File(path).absolute.uri;
    final {'packages': packages as List<Object?>} =
        jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
    return Packages([
      for (final package in packages) Package._read(file, package! as Map),
    ]);
  }

  /// The configuration that `pub` wrote for the program at [path], which is in
  /// the nearest directory around that has one, if any does.
  static File? fileAround(String path) {
    for (var at = File(path).absolute.parent; ; at = at.parent) {
      final file = File.fromUri(
        at.uri.resolve('.dart_tool/package_config.json'),
      );
      if (file.existsSync()) return file;
      if (at.parent.path == at.path) return null;
    }
  }

  /// Those that [fileAround] names.
  static Packages around(String path) => switch (fileAround(path)) {
    final file? => read(file.path),
    null => Packages([]),
  };

  Package? operator [](String name) => _byName[name];

  Iterable<String> get names => _byName.keys;

  /// The package that the file at [uri] is in.
  Package? of(Uri uri) {
    final text = '$uri';
    for (final package in _all) {
      if (text.startsWith('${package.root}')) return package;
    }
    return null;
  }
}
