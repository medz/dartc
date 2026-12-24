import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/token.dart';

import 'linked.dart';
import 'standard.dart';

/// [libraries] without documentation, which no compilation reads.
StandardLibraries stripLibraries(StandardLibraries libraries) =>
    StandardLibraries(
      () => {
        for (final MapEntry(key: path, value: text) in libraries.files.entries)
          path: path.endsWith('.dart') ? _withoutDocumentation(text) : text,
      },
    );

/// [libraries] as the text of one string constant, for a compiler that has
/// them inside. Each character is a byte of the compressed files.
String packLibraries(StandardLibraries libraries) => latin1.decode(
  ZLibCodec(level: 9).encode(utf8.encode(jsonEncode(libraries.files))),
);

/// The libraries that [packLibraries] made [text] of.
StandardLibraries unpackLibraries(String text, [LinkedLibraries? linked]) =>
    StandardLibraries(() {
      final files = utf8.decode(ZLibCodec().decode(latin1.encode(text)));
      return (jsonDecode(files) as Map<String, Object?>).cast();
    }, linked: linked);

/// Problems are reported by line, so each comment leaves its line behind.
String _withoutDocumentation(String source) {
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
      if (!comment.lexeme.startsWith('///')) continue;
      kept.write(source.substring(from, comment.offset));
      from = comment.end;
    }
  }
  return '$kept${source.substring(from)}';
}
