import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:dartc_compiler/source.dart';
import 'package:dartc_compiler/src/lower/dispatch.dart' show elementsOffset;
import 'package:dartc_compiler/src/source/patch.dart' show patchLibrary;

/// Adds compiler-private implementation and trace hooks to its build SDK.
SdkSources compactSdk(SdkSources sdk, Directory runtime) {
  String source(String name) =>
      File.fromUri(runtime.absolute.uri.resolve('$name.dart'))
          .readAsStringSync();
  final files = {...sdk.files};
  final lib = '${sdk.root}/lib';
  files['$lib/_heap/cold.dart'] =
      '${source('cold')}\nconst coldPayloadOffset = $elementsOffset;\n';
  for (final library in ['core', 'async']) {
    final prefix = '$lib/$library/';
    final main = files['$prefix$library.dart']!;
    final parts = parseString(
      content: main,
      path: '$library.dart',
      throwIfDiagnostics: false,
    ).unit.directives.whereType<PartDirective>();
    final sources = {
      '$library.dart': main,
      for (final part in parts)
        part.uri.stringValue!: files['$prefix${part.uri.stringValue!}']!,
    };
    final output = patchLibrary(sources, '$library.dart', {
      'compiler-$library.dart': source(library),
    }, added: 'compact');
    for (final e in output.entries) {
      files['$prefix${e.key}'] = e.value;
    }
  }
  return SdkSources(
    files,
    sdk.names,
    assets: sdk.assets,
    declared: sdk.declared,
  );
}
