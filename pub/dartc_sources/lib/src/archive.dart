import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_digest/dartc_digest.dart';
import 'package:dartc_syntax/dartc_syntax.dart' show Tokens;

import 'cache.dart';
import 'standard.dart';

/// The libraries of [checkout] as the text of one string constant, for the
/// compiler that is built from it and has them inside: the digest of
/// [checkerOf], then each character a byte of the compressed files. The digest
/// is outside them, so that the text is as long whatever it says.
String packLibraries(Uri checkout) {
  final files = {
    for (final MapEntry(:key, :value) in StandardLibraries.read(
      checkout,
    ).files.entries)
      key: _withoutLineComments(value),
  };
  final lengths = utf8.encode(
    jsonEncode(files.map((path, text) => MapEntry(path, text.length))),
  );
  final packed = BytesBuilder(copy: false)
    ..add((ByteData(4)..setUint32(0, lengths.length)).buffer.asUint8List())
    ..add(lengths);
  files.values.forEach(packed.add);
  return '${checkerOf(files, checkout)}'
      '${latin1.decode(_codec.encode(packed.takeBytes()))}';
}

/// The digest of all that decides which errors a compiler with the libraries
/// [files] finds: those, and the sources of every package that the compiler of
/// [checkout] is made of. A package that the compiler does not depend on
/// changes nothing in it.
String checkerOf(Map<String, Uint8List> files, Uri checkout) {
  final config = checkout.resolve('.dart_tool/package_config.json');
  final used = compilerPackages(checkout);
  final digests = <String>[];
  for (final package in _packages(config)) {
    final {'name': name as String, 'rootUri': root as String} = package;
    final lib = Directory.fromUri(config.resolve('$root/lib/'));
    if (!used.contains(name) || !lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final path = file.uri.path.substring(lib.uri.path.length);
      digests.add('$name/$path ${hexOf(sha256(file.readAsBytesSync()))}');
    }
  }
  for (final MapEntry(key: path, value: text) in files.entries) {
    digests.add('$path ${hexOf(sha256(text))}');
  }
  return hexOf(sha256(utf8.encode((digests..sort()).join('\n'))));
}

/// The packages that the entry of the compiler imports, and all that they
/// depend on, apart from what only their development needs.
Set<String> compilerPackages(Uri checkout) {
  final graph = checkout.resolve('.dart_tool/package_graph.json');
  final dependencies = {
    for (final package in _packages(graph))
      package['name']! as String: (package['dependencies']! as List)
          .cast<String>(),
  };
  final used = <String>{};
  final found = <String>['dartc_command', 'dartc_sources'];
  while (found.isNotEmpty) {
    final name = found.removeLast();
    if (used.add(name)) found.addAll(dependencies[name]!);
  }
  return used;
}

/// The packages that a file of pub names.
Iterable<Map<String, Object?>> _packages(Uri file) {
  final {'packages': packages as List<Object?>} =
      jsonDecode(File.fromUri(file).readAsStringSync()) as Map<String, Object?>;
  return packages.cast<Map<String, Object?>>();
}

/// The libraries that [packLibraries] made [text] of. Which packages have no
/// errors is kept where [environment] tells.
StandardLibraries unpackLibraries(
  String text, {
  Map<String, String>? environment,
}) {
  // A digest in hexadecimal digits.
  const digits = 64;
  final packed = latin1.encode(text.substring(digits));
  final bytes = Uint8List.fromList(_codec.decode(packed));
  var at = 4 + ByteData.sublistView(bytes).getUint32(0);
  final lengths = jsonDecode(
    utf8.decode(Uint8List.sublistView(bytes, 4, at)),
  ) as Map<String, Object?>;
  return StandardLibraries(
    {
      for (final MapEntry(key: path, value: length) in lengths.entries)
        path: Uint8List.sublistView(bytes, at, at += length! as int),
    },
    cache: Cache.of(environment ?? Platform.environment),
    checker: text.substring(0, digits),
  );
}

/// The compiler carries the text inside it, so there is no checksum.
final _codec = ZLibCodec(level: ZLibOption.maxLevel, raw: true);

/// Problems are reported by line, so each comment leaves its line behind.
/// A comment that names a language version stays, since it says how to read
/// its library.
Uint8List _withoutLineComments(Uint8List source) {
  final kept = BytesBuilder();
  var from = 0;
  Tokens().scan(source, 0, null, (start, end) {
    final text = utf8.decode(Uint8List.sublistView(source, start, end));
    if (text.startsWith('// @dart')) return;
    kept.add(Uint8List.sublistView(source, from, start));
    from = end;
  });
  kept.add(Uint8List.sublistView(source, from));
  return kept.takeBytes();
}
