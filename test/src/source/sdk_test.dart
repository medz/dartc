import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';
import 'package:analyzer/file_system/overlay_file_system.dart';
import 'package:analyzer/file_system/physical_file_system.dart';
import 'package:crypto/crypto.dart';
import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';
import 'package:test/test.dart';

import '../../support/compiler.dart';

/// The SHA-256 of the paths and bytes of `src/sdk/std`.
const _stdDigest =
    '3a471525b9c3fdf9f962654d6615ec566e75cb7c9bbd4f739244b911d3aac0a9';

void main() {
  for (final target in Target.values) {
    test('the patched libraries have no errors for $target', () async {
      final sdk = await packagedSdk(target);
      final files = OverlayResourceProvider(PhysicalResourceProvider.INSTANCE);
      sdk.install(files);
      final directory = writeSources({'main.dart': ''});
      final path = '${directory.path}/main.dart';
      final contexts = AnalysisContextCollection(
        includedPaths: [path],
        sdkPath: sdk.root,
        resourceProvider: files,
      );
      addTearDown(contexts.dispose);
      final session = contexts.contextFor(path).currentSession;
      final found = <String>[];
      for (final uri in sdk.libraries) {
        final library = await session.getLibraryByUri(uri);
        final result = await session.getResolvedLibraryByElement(
          (library as LibraryElementResult).element,
        );
        for (final unit in (result as ResolvedLibraryResult).units) {
          for (final diagnostic in unit.diagnostics) {
            if (diagnostic.severity != Severity.error) continue;
            found.add('$uri: ${diagnostic.message}');
          }
        }
      }
      // Every enum gets this member from the compiler.
      expect(found, [
        "dart:core: Missing concrete implementation of 'getter Enum._name'.",
      ]);
    });
  }

  test('programs see the libraries that are compiled', () async {
    final program = await load('void main() { print(1); }');
    final uris = {for (final library in program.sdk) '${library.element.uri}'};
    expect(uris, containsAll(['dart:core', 'dart:_heap/types.dart']));
    final core = program.sdk.firstWhere(
      (library) => library.element.isDartCore,
    );
    expect(
      program.main.element.typeProvider.objectElement.library,
      core.element,
    );
    expect(core.element.getClass('_GrowableList'), isNotNull);
  });

  test('only libraries that programs reach are resolved', () async {
    Future<Set<String>> reached(Map<String, String> files) async {
      final directory = writeSources(files);
      final program = await loadProgram(
        '${directory.path}/main.dart',
        sdk: await packagedSdk(),
      );
      return {for (final library in program.sdk) '${library.element.uri}'};
    }

    final least = await reached({'main.dart': 'void main() {}'});
    expect(least, isNot(contains('dart:io')));
    expect(least, contains('dart:_heap/collector.dart'));
    for (final files in [
      {'main.dart': "import 'dart:io';\nvoid main() {}"},
      {'main.dart': "export 'dart:io';\nvoid main() {}"},
      {
        'main.dart': "import 'a.dart';\nvoid main() {}",
        'a.dart': "export 'b.dart';",
        'b.dart': "import 'dart:io';",
      },
    ]) {
      expect(await reached(files), {
        ...least,
        'dart:io',
        'dart:_http',
        'dart:nativewrappers',
      });
    }
  });

  test('an archive preserves the installed SDK of every target', () async {
    final files = await packagedSdkFiles();
    final sdks = [for (final target in Target.values) sdkFor(target, files)];
    // A part can be absent, empty or differ inside a surrogate pair.
    const parts = ['', 'x🙂x', 'x🙃x'];
    for (final (index, sdk) in sdks.indexed) {
      for (var mask = 1; mask < 1 << sdks.length; mask++) {
        if (mask & (1 << index) != 0) {
          sdk.files['optional/$mask'] = parts[index % parts.length];
        }
      }
    }
    final archive = SdkArchive(SdkArchive.pack(sdks));
    for (final (index, sdk) in sdks.indexed) {
      final installed = archive.view(index);
      expect(installed.files, sdk.files);
      expect(installed.libraries, sdk.libraries);
    }
  });

  test('the official sources are as they were', () async {
    final files = await packagedSdkFiles();
    expect(files['std/version']!.trim(), '3.14.0');
    // Changes only with a new upstream snapshot, never by formatting or edits.
    final std = Directory('src/sdk/std');
    final paths = [
      for (final file in std.listSync(recursive: true).whereType<File>())
        // Not what Finder leaves, such as .DS_Store.
        if (!file.uri.pathSegments.last.startsWith('.'))
          file.path.substring(std.path.length + 1),
    ]..sort();
    final digest = sha256.convert([
      for (final path in paths) ...[
        ...utf8.encode('$path\n'),
        ...File('${std.path}/$path').readAsBytesSync(),
      ],
    ]);
    expect('$digest', _stdDigest);
  });
}
