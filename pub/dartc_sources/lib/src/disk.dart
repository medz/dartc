import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_analysis/dartc_analysis.dart';
import 'package:dartc_syntax/dartc_syntax.dart';

import 'packages.dart';
import 'standard.dart';

/// The sources of a program. Each has one name: `package:` for a file in the
/// libraries of a package, `dart:` for one of the language, and the path of
/// any other.
final class Disk(
  final StandardLibraries standard,
  final Packages packages,

  /// What the program is told of its environment.
  final Map<String, String> declared, {

  /// Whether traces tell lines and who waits.
  final bool tracesLines = false,
}) implements Sources {
  final Map<String, String> _environment = StandardLibraries.environment(
    declared,
  );

  @override
  final Uri core = Uri.parse('dart:core');

  /// The name of the file at [file].
  Uri nameOf(Uri file) {
    final package = packages.of(file);
    final text = '$file', libraries = '${package?.libraries}';
    return package != null && text.startsWith(libraries)
        ? Uri.parse(
            'package:${package.name}/${text.substring(libraries.length)}',
          )
        : file;
  }

  /// Where the source with the [name] is, or null for one of the language and
  /// where there is no such package.
  Uri? fileOf(Uri name) {
    if (!name.isScheme('package')) return name.isScheme('file') ? name : null;
    final parts = name.pathSegments;
    if (parts.isEmpty) return null;
    final [package, ...rest] = parts;
    return packages[package]?.libraries.resolve(rest.map(_encoded).join('/'));
  }

  static String _encoded(String segment) => Uri.encodeComponent(segment);

  /// What the library [from] means by [uri]. A path that starts with a slash
  /// starts at the libraries of its package, if it is in one.
  /// [Reference](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L21104-L21107)
  @override
  Uri resolve(Uri from, String uri) {
    final Uri asked;
    try {
      asked = Uri.parse(uri);
    } on FormatException {
      return Uri(scheme: 'invalid', path: uri);
    }
    final inside = StandardLibraries.pathOf(from);
    if (inside != null) {
      if (!asked.hasScheme) {
        return StandardLibraries.nameOf(
          '${Uri.parse(inside).resolveUri(asked)}',
        );
      }
      if (asked.isScheme('package') && !isSystem(asked)) {
        final [package, ...rest] = asked.path.split('/');
        return StandardLibraries.nameOf(
          StandardLibraries.pathInPackage(package, rest.join('/')),
        );
      }
    }
    if (StandardLibraries.pathOf(asked) case final path?) {
      return StandardLibraries.nameOf(path);
    }
    if (asked.hasScheme && !asked.isScheme('file')) return asked;
    if (from.isScheme('package') &&
        asked.hasAbsolutePath &&
        !asked.hasScheme &&
        !asked.hasAuthority) {
      return Uri.parse('package:${from.pathSegments.first}${asked.path}');
    }
    return nameOf((fileOf(from) ?? from).resolveUri(asked));
  }

  @override
  Uint8List? read(Uri source) {
    if (StandardLibraries.pathOf(source) case final path?) {
      final other = tracesLines ? null : StandardLibraries.namesOnly[path];
      return standard.files[other ?? path]?.call();
    }
    final file = fileOf(source);
    if (file == null) return null;
    try {
      return File.fromUri(file).readAsBytesSync();
    } on FileSystemException {
      return null;
    }
  }

  @override
  LanguageVersion versionOf(Uri source) {
    if (isSystem(source)) return .latest;
    final file = fileOf(source);
    return file == null ? .latest : packages.of(file)?.version ?? .latest;
  }

  @override
  bool isSystem(Uri source) => StandardLibraries.pathOf(source) != null;

  @override
  String? environment(String name) => _environment[name];

  /// How errors name [source].
  String pathOf(Uri source) {
    if (StandardLibraries.pathOf(source) case final path?) {
      return 'package:dartc_libraries/$path';
    }
    return fileOf(source)?.toFilePath() ?? '$source';
  }
}
