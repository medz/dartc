import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_analysis/dartc_analysis.dart';
import 'package:dartc_syntax/dartc_syntax.dart';
import 'package:test/test.dart';

import 'disk.dart';

/// The sources of the disk, and some in memory.
final class _Snippet(final Sources _others, final Map<Uri, String> _codes)
    implements Sources {
  @override
  Uri get core => _others.core;

  @override
  Uri resolve(Uri from, String uri) => _others.resolve(from, uri);

  @override
  Uint8List? read(Uri source) => switch (_codes[source]) {
    final code? => utf8.encode(code),
    null => _others.read(source),
  };

  @override
  LanguageVersion versionOf(Uri source) => _others.versionOf(source);

  @override
  bool isSystem(Uri source) => _others.isSystem(source);

  @override
  String? environment(String name) => _others.environment(name);
}

final _checkout = Directory.current.uri.resolve('../../');
final _sources = DiskSources(_checkout);

/// Expects that all of [code] is allowed but the lines with `//!`. In one
/// statement, only the first of those can be found. It is a part of the library
/// [around] if there is one, which names it 'snippet.dart'.
void expectRules(String code, {String? around}) {
  final lines = code.split('\n'), uri = _checkout.resolve('snippet.dart');
  final root = around == null ? uri : _checkout.resolve('around.dart');
  final codes = {uri: code, root: ?around};
  final program = Program(_Snippet(_sources, codes), root);
  expect(
    {
      for (final failure in Checks(program).failuresIn(program.libraries.root))
        '\n'.allMatches(code.substring(0, failure.offset)).length:
            failure.message,
    },
    {
      for (final (index, line) in lines.indexed)
        if (line.split('//! ') case [_, final message]) index: message,
    },
  );
}
