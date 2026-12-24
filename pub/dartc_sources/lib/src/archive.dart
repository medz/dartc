import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/token.dart';

import 'standard.dart';

/// [libraries] as the text of one string constant, for a compiler that has
/// them inside. Each character is a byte of the compressed files.
String packLibraries(StandardLibraries libraries) {
  final files = {
    for (final MapEntry(key: path, value: text) in libraries.files.entries)
      path: path.endsWith('.dart') ? _withoutLineComments(text) : text,
  };
  return latin1.decode(
    ZLibCodec(level: 9).encode(utf8.encode(jsonEncode(files))),
  );
}

/// The libraries that [packLibraries] made [text] of.
StandardLibraries unpackLibraries(String text) {
  final files = utf8.decode(ZLibCodec().decode(latin1.encode(text)));
  return StandardLibraries((jsonDecode(files) as Map<String, Object?>).cast());
}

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
