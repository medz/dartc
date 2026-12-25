import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_analysis/dartc_analysis.dart';
import 'package:dartc_syntax/dartc_syntax.dart';

final class _Package(
  final String name,
  final Uri root,
  final Uri libraries,
  final LanguageVersion version,
) {
  factory read(Uri file, Map<Object?, Object?> package) {
    final root = file.resolve('${package['rootUri']}/');
    final version = '${package['languageVersion']}'.split('.').map(int.parse);
    return _Package(
      '${package['name']}',
      root,
      root.resolve('${package['packageUri']}'),
      .new(version.first, version.last),
    );
  }
}

/// Sources on the disk. The libraries of the language are those of the
/// repository [checkout].
base class DiskSources(final Uri checkout, {Uri? program}) implements Sources {
  /// Where the packages of the program are told.
  final Uri _program = program ?? checkout;
  late final Uri libraries = checkout.resolve('pub/dartc_libraries/lib/');

  late final _own = _packagesOf(checkout);
  late final _others = _program == checkout ? _own : _packagesOf(_program);
  late final _packages = [..._others, ..._own]
    ..sort((a, b) => '${b.root}'.length - '${a.root}'.length);
  List<(String, Uri)> get packages => [
    for (final one in _packages) (one.name, one.libraries),
  ];

  late final _byName = {
    for (final one in [..._own, ..._others]) one.name: one.libraries,
  };

  static List<_Package> _packagesOf(Uri program) {
    final file = program.resolve('.dart_tool/package_config.json');
    final config = jsonDecode(File.fromUri(file).readAsStringSync()) as Map;
    return [
      for (final package in config['packages'] as List)
        _Package.read(file, package as Map),
    ];
  }

  @override
  late final Uri core = libraries.resolve('core/core.dart');

  @override
  Uri resolve(Uri from, String uri) {
    final parsed = Uri.parse(uri);
    if (parsed.isScheme('dart')) {
      final name = parsed.path.replaceFirst('dartc.', '');
      return libraries.resolve('$name/$name.dart');
    }
    if (!parsed.isScheme('package')) return from.resolveUri(parsed);
    final [package, ...rest] = parsed.pathSegments;
    return _byName[package]!.resolve(rest.join('/'));
  }

  @override
  Uint8List? read(Uri source) {
    final file = File.fromUri(source);
    return file.existsSync() ? file.readAsBytesSync() : null;
  }

  @override
  LanguageVersion versionOf(Uri source) {
    if (isSystem(source)) return .latest;
    final name = '$source';
    for (final package in _packages) {
      if (name.startsWith('${package.root}')) return package.version;
    }
    return .latest;
  }

  @override
  bool isSystem(Uri source) => '$source'.startsWith('$libraries');

  @override
  String? environment(String name) =>
      name.startsWith('dart.library.') &&
          !const {
            'js',
            'js_interop',
            'html',
            'mirrors',
          }.contains(name.substring(13))
      ? 'true'
      : null;
}
