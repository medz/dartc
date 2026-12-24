import 'dart:io';

import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

import 'support/interface.dart';
import 'support/sdk.dart';

void main() {
  final ours = openLibraries(ours: true);
  final official = openLibraries(ours: false);
  final names = [
    for (final directory in Directory('lib').listSync().whereType<Directory>())
      if (directory.uri.pathSegments.reversed.skip(1).first case final name
          when StandardLibraries.public.contains(name) ||
              const ['_http', 'internal'].contains(name))
        name,
  ]..sort();

  for (final name in names) {
    test('dart:$name declares what the SDK declares', () async {
      final expected = (await official.getLibraryByUri(
        'dart:$name',
      ) as LibraryElementResult).element;
      final actual = (await ours.getLibraryByUri(
        'dart:$name',
      ) as LibraryElementResult).element;
      // The analyzer knows FutureOr by the name of its library.
      expect(actual.name, expected.name);
      expect(
        _differences(publicInterface(actual), publicInterface(expected)),
        isEmpty,
      );
    });

    test('dart:$name has no static errors', () async {
      final library = await ours.getResolvedLibraryByElement(
        (await ours.getLibraryByUri(
          'dart:$name',
        ) as LibraryElementResult).element,
      ) as ResolvedLibraryResult;
      expect([
        for (final unit in library.units)
          for (final found in unit.diagnostics)
            if (found.severity == Severity.error)
              '${unit.path}:'
                  '${unit.lineInfo.getLocation(found.offset)}: ${found.message}',
      ], isEmpty);
    });
  }
}

/// What [actual] lacks, adds or declares in another way.
List<String> _differences(
  Map<String, String> actual,
  Map<String, String> expected,
) => [
  for (final name in {...expected.keys, ...actual.keys})
    if (actual[name] != expected[name])
      '$name: ${actual[name]}, not ${expected[name]}',
];
