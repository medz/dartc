import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_analysis/dartc_analysis.dart';

/// Sources on the disk. The libraries of the language are those of the
/// repository [checkout].
final class DiskSources(final Uri checkout) implements Sources {
  late final Uri libraries = checkout.resolve('pub/dartc_libraries/lib/');

  /// The places of packages by their names.
  late final Map<String, Uri> _packages = () {
    final file = checkout.resolve('.dart_tool/package_config.json');
    final config = jsonDecode(File.fromUri(file).readAsStringSync());
    return {
      for (final package in (config as Map)['packages'] as List)
        package['name'] as String: file
            .resolve('${package['rootUri']}/')
            .resolve('${package['packageUri']}'),
    };
  }();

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
    return _packages[package]!.resolve(rest.join('/'));
  }

  @override
  Uint8List? read(Uri source) {
    final file = File.fromUri(source);
    return file.existsSync() ? file.readAsBytesSync() : null;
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
