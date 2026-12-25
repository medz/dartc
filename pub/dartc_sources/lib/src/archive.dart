import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/token.dart';

import 'package:dartc_digest/dartc_digest.dart';

import 'cache.dart';
import 'session.dart';
import 'standard.dart';

/// The libraries of [checkout] as the text of one string constant, for the
/// compiler that is built from it and has them inside: the digest of
/// [checkerOf], then each character a byte of the compressed files. The digest
/// is outside them, so that the text is as long whatever it says.
Future<String> packLibraries(Uri checkout) async {
  final libraries = StandardLibraries.read(checkout);
  final files = {
    for (final MapEntry(key: path, value: text) in libraries.files.entries)
      path: path.endsWith('.dart') ? _withoutLineComments(text) : text,
  };
  final outlines = await linkOutlines(StandardLibraries(files));
  final packed = _codec.encode(utf8.encode(jsonEncode([files, outlines])));
  return '${checkerOf(files, checkout)}${latin1.decode(packed)}';
}

/// The digest of all that decides which errors a compiler with the libraries
/// [files] finds: those, and the sources of every package that the compiler of
/// [checkout] is made of. The analyzer uses some of them, and dartc, which
/// compiles itself, may be what gets one wrong. A package that the compiler
/// does not depend on changes nothing in it.
String checkerOf(Map<String, String> files, Uri checkout) {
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
  return hexOf(sha256(utf8.encode(jsonEncode([files, digests..sort()]))));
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

/// The libraries that [packLibraries] made [text] of. What the analyzer links
/// of them is kept where [environment] tells.
StandardLibraries unpackLibraries(
  String text, {
  Map<String, String>? environment,
}) {
  // A digest in hexadecimal digits.
  const digits = 64;
  final packed = latin1.encode(text.substring(digits));
  final [files as Map<String, Object?>, outlines as Map<String, Object?>] =
      jsonDecode(utf8.decode(_codec.decode(packed))) as List;
  return StandardLibraries(
    files.cast(),
    outlines: outlines.cast(),
    cache: Cache.of(environment ?? Platform.environment),
    checker: text.substring(0, digits),
  );
}

/// The compiler carries the text inside it, so there is no checksum.
final _codec = ZLibCodec(level: ZLibOption.maxLevel, raw: true);

/// Problems are reported by line, so each comment leaves its line behind.
/// A comment that names a language version stays, since it says how to read
/// its library.
String _withoutLineComments(String source) {
  final kept = StringBuffer();
  var from = 0;
  for (
    Token? token = parseString(content: source).unit.beginToken;
    token != null;
    token = token.isEof ? null : token.next
  ) {
    for (
      Token? comment = token.precedingComments;
      comment != null;
      comment = comment.next
    ) {
      final text = comment.lexeme;
      if (!text.startsWith('//') || text.startsWith('// @dart')) continue;
      kept.write(source.substring(from, comment.offset));
      from = comment.end;
    }
  }
  return '$kept${source.substring(from)}';
}
