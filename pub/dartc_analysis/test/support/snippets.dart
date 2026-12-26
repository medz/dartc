import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_analysis/dartc_analysis.dart';
import 'package:dartc_syntax/dartc_syntax.dart';
import 'package:test/test.dart';

import 'disk.dart';

/// The sources of the disk, and one in memory.
final class _Snippet(final Sources _others, final Uri _uri, final String _code)
    implements Sources {
  @override
  Uri get core => _others.core;

  @override
  Uri resolve(Uri from, String uri) => _others.resolve(from, uri);

  @override
  Uint8List? read(Uri source) =>
      source == _uri ? utf8.encode(_code) : _others.read(source);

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
/// statement, only the first of those can be found.
void expectRules(String code) {
  final lines = code.split('\n'), uri = _checkout.resolve('snippet.dart');
  final program = Program(_Snippet(_sources, uri, code), uri);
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
