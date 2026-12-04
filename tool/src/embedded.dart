import 'dart:convert';
import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';

/// Writes an entry point that carries the patched SDK for every target.
Future<File> writeEmbedded(String name, String imports, String body) async {
  final sdks = [
    for (final target in Target.values)
      for (final provider in TlsProvider.values)
        await packagedSdk(target, provider),
  ];
  String literal(Object value) => jsonEncode(value).replaceAll(r'$', r'\$');
  final declaration =
      '''
final _sdk = SdkArchive(${literal(SdkArchive.pack(sdks))}, const ${literal(sdks.first.assets)});
SdkSources embeddedSdk(CompileOptions options) =>
    _sdk.view(options.target.index * TlsProvider.values.length + options.tlsProvider.index)
        .withEnvironment(options.environment);''';
  final directory = Directory('.dart_tool/dartc')..createSync(recursive: true);
  return File('${directory.path}/$name.dart')..writeAsStringSync('''
import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/source.dart';
$imports
$declaration

$body''');
}

/// Writes the standalone compiler entry point.
Future<File> writeCommandEntry() => writeEmbedded(
  'main',
  '''
import 'dart:io';

// The rest of the driver is for where the libraries are files.
import 'package:dartc_compiler/src/driver/command.dart';
''',
  '''
Future<void> main(List<String> arguments) async {
  exitCode = await runCommand(
    arguments,
    output: stdout,
    errors: stderr,
    sdk: embeddedSdk,
  );
}
''',
);

/// Writes the native compiler entry point shared by the public interfaces.
Future<File> writeLibraryEntry() => writeEmbedded(
  'library',
  '''
import 'dart:ffi';
import 'package:dartc/interop.dart';
import 'package:dartc_compiler/src/driver/bridge.dart';
''',
  '''
@Export<Void Function(Pointer<Uint8>, IntPtr, Pointer<UintPtr>)>(
  symbol: 'dartc_invoke',
)
void invoke(Pointer<Uint8> request, int length, Pointer<UintPtr> out) =>
    invokeCompiler(request, length, out, embeddedSdk);
''',
);
