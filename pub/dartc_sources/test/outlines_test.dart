// Only the analyzer's own parts tell what it links.
// ignore_for_file: implementation_imports
import 'dart:io';
import 'dart:typed_data';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/src/dart/analysis/file_state.dart';
import 'package:analyzer/src/dart/analysis/library_context.dart';
import 'package:analyzer/src/dart/element/element.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:dartc_sources/src/outlines.dart';
import 'package:dartc_sources/src/session.dart';
import 'package:test/test.dart';

/// The outline of each cycle of [standard], by the path of its first library.
/// It is linked from files that are parsed with all their statements if
/// [complete].
Future<Map<String, Uint8List>> _outlines(
  StandardLibraries standard, {
  required bool complete,
}) async {
  final outlines = <String, Uint8List>{};
  await linkStandard(standard, (
    load: (context, cycle, performance) {
      LibraryContext.sourceCycles.load(context, cycle, performance);
      for (final library in cycle.libraries) {
        _forgetSuper(context.elementFactory.libraryOfUri2(library.file.uri));
      }
      final path = cycle.libraries.first.file.path;
      outlines[path] = outlineOf(context, cycle);
    },
    loadUnit: (file, previous, performance) {
      final unit = FileState.sourceUnit(file, previous, performance);
      // The linker parses a file itself that it finds no syntax tree of.
      if (complete) file.takeParsedUnitForLinking();
      return unit;
    },
    storesBytes: false,
  ));
  return outlines;
}

/// Drops from [library] whether a member invokes itself on `super`, which its
/// statements tell. Only a check reads it that the compiler does not make.
void _forgetSuper(LibraryElement library) {
  for (final InstanceElement(:getters, :setters, :methods) in [
    ...library.classes,
    ...library.enums,
  ]) {
    for (final member in [...getters, ...setters, ...methods]) {
      for (final fragment in member.fragments) {
        (fragment as ExecutableFragmentImpl).invokesSuperSelf = false;
      }
    }
  }
}

void main() {
  final checkout = Directory('pub').existsSync()
      ? Directory.current.uri
      : Directory.current.uri.resolve('../../');
  final standard = StandardLibraries.read(checkout);

  test('no outline depends on a statement that is not parsed', () async {
    final parsed = await _outlines(standard, complete: false);
    final expected = await _outlines(standard, complete: true);
    expect(parsed, hasLength(9));
    expect(parsed.keys, expected.keys);
    for (final MapEntry(key: path, value: bytes) in parsed.entries) {
      expect(cacheName(bytes), cacheName(expected[path]!), reason: path);
    }
  });

  test('no statement of the libraries has a syntax error', () {
    standard.files.forEach((path, text) {
      if (path.endsWith('.dart')) parseString(content: text, path: path);
    });
  });
}
