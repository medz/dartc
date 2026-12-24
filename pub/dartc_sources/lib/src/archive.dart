import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/token.dart';

import 'cache.dart';
import 'session.dart';
import 'standard.dart';

/// [libraries] as the text of one string constant, for a compiler that has
/// them inside. Each character is a byte of the compressed files.
Future<String> packLibraries(StandardLibraries libraries) async {
  final files = {
    for (final MapEntry(key: path, value: text) in libraries.files.entries)
      path: path.endsWith('.dart') ? _withoutLineComments(text) : text,
  };
  final outlines = await linkOutlines(StandardLibraries(files));
  return latin1.decode(
    _codec.encode(utf8.encode(jsonEncode([files, outlines]))),
  );
}

/// The libraries that [packLibraries] made [text] of. What the analyzer links
/// of them is kept where [environment] tells.
StandardLibraries unpackLibraries(
  String text, {
  Map<String, String>? environment,
}) {
  final [files as Map<String, Object?>, outlines as Map<String, Object?>] =
      jsonDecode(utf8.decode(_codec.decode(latin1.encode(text)))) as List;
  return StandardLibraries(
    files.cast(),
    outlines: outlines.cast(),
    cache: Cache.of(environment ?? Platform.environment),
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
