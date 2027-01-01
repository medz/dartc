import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_analysis/dartc_analysis.dart' as analysis;
import 'package:dartc_sources/dartc_sources.dart';
import 'package:dartc_syntax/dartc_syntax.dart' show LanguageVersion;

final _standard = StandardLibraries.read(
  Directory.current.uri.resolve('../../'),
);

/// What our `dart:` libraries declare, as programs see them.
analysis.Program openLibraries() =>
    Program.load('test/support/libraries.dart', _standard).tables;

/// What the libraries of the Dart SDK at [path] declare.
analysis.Program openSdk(String path) {
  final entry = File('test/support/libraries.dart').absolute.uri;
  return analysis.Program(
    _Sdk(Directory('$path/lib').absolute.uri),
    entry,
    skipsBodies: (_) => true,
  );
}

extension Libraries on analysis.Program {
  /// The library dart:[name].
  analysis.Library standard(String name) =>
      libraries.all.firstWhere((library) => '${library.uri}' == 'dart:$name');
}

/// The sources of the Dart SDK whose libraries are at [_root].
final class _Sdk(final Uri _root) implements analysis.Sources {
  /// The file of each library, below the root.
  late final Map<String, String> _files = () {
    final text = File.fromUri(_root.resolve('libraries.json'));
    final targets = jsonDecode(text.readAsStringSync()) as Map;
    final libraries = (targets['vm_common'] as Map)['libraries'] as Map;
    return {
      for (final MapEntry(key: name, value: library) in libraries.entries)
        name as String: (library as Map)['uri'] as String,
    };
  }();

  @override
  final Uri core = Uri.parse('dart:core');

  /// A part of the library `dart:a` has the name `dart:a/` and its path from
  /// there.
  @override
  Uri resolve(Uri from, String uri) {
    final asked = Uri.parse(uri);
    if (asked.hasScheme) return asked;
    final [library, ...inside] = from.path.split('/');
    return Uri.parse(
      'dart:$library/${inside.isEmpty ? uri : Uri.parse(inside.join('/')).resolveUri(asked)}',
    );
  }

  @override
  Uint8List? read(Uri source) {
    final [library, ...inside] = source.path.split('/');
    final main = _files[library];
    final file = !isSystem(source)
        ? source
        : main == null
        ? null
        : _root.resolve(main).resolve(inside.join('/'));
    if (file == null) return null;
    final bytes = File.fromUri(file).readAsBytesSync();
    if (source != core) return bytes;
    // It exports the class only, and our front end looks for it inside.
    final text = utf8.decode(bytes);
    return utf8.encode(
      text.replaceFirst(
        '\nimport',
        "\nimport 'dart:async' show Future; import",
      ),
    );
  }

  @override
  LanguageVersion versionOf(Uri source) => .latest;

  @override
  bool isSystem(Uri source) => source.isScheme('dart');

  @override
  String? environment(String name) => _standard.environment(const {})[name];
}
