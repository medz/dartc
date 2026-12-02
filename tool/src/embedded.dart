import 'dart:convert';
import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';

/// Writes an entry point that carries the patched SDK for every target.
Future<File> writeEmbedded(
  String name,
  String imports,
  String body, {
  bool paged = false,
}) async {
  final sdks = [
    for (final target in Target.values)
      for (final provider in TlsProvider.values)
        await packagedSdk(target, provider),
  ];
  String literal(Object value) => jsonEncode(value).replaceAll(r'$', r'\$');
  final declaration = paged
      ? _mappedSources(sdks, literal)
      : '''
final _sdk = SdkArchive(${literal(SdkArchive.pack(sdks))}, const ${literal(sdks.first.assets)});
SdkSources embeddedSdk(CompileOptions options) =>
    _sdk.view(options.target.index * TlsProvider.values.length + options.tlsProvider.index)
        .withEnvironment(options.environment);''';
  final directory = Directory('.dart_tool/dartc')..createSync(recursive: true);
  return File('${directory.path}/$name${paged ? '-pages' : ''}.dart')
    ..writeAsStringSync('''
import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/source.dart';
$imports
$declaration

$body''');
}

/// A paged native program shares identical source literals and can read them
/// straight from its immutable image. The outer image compresses the TLS
/// assets together with the source; stored DEFLATE blocks preserve their ABI.
String _mappedSources(List<SdkSources> sdks, String Function(Object) literal) {
  final shared = {
    for (final e in sdks.first.files.entries)
      if (sdks.every((sdk) => sdk.files[e.key] == e.value)) e.key: e.value,
  };
  final deflate = ZLibCodec(raw: true, level: 0);
  final assets = {
    for (final e in sdks.first.assets.entries)
      e.key: latin1.decode(
        deflate.encode(deflate.decode(latin1.encode(e.value))),
      ),
  };
  final text = StringBuffer()
    ..writeln('const _commonFiles = <String,String>${literal(shared)};')
    ..writeln('const _assets = <String,String>${literal(assets)};')
    ..writeln('final _sources = <SdkSources>[');
  for (final sdk in sdks) {
    final changed = {
      for (final e in sdk.files.entries)
        if (!shared.containsKey(e.key)) e.key: e.value,
    };
    text.writeln(
      'SdkSources(const {..._commonFiles, ...<String,String>${literal(changed)}}, const <String>${literal(sdk.names)}, assets: _assets),',
    );
  }
  return (text
        ..writeln('];')
        ..write('''SdkSources embeddedSdk(CompileOptions options) =>
      _sources[options.target.index * TlsProvider.values.length + options.tlsProvider.index]
          .withEnvironment(options.environment);'''))
      .toString();
}

/// Writes the standalone compiler entry point.
Future<File> writeCommandEntry({bool paged = false}) => writeEmbedded(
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
  paged: paged,
);

/// Writes the native compiler entry point shared by the public interfaces.
Future<File> writeLibraryEntry({bool paged = false}) => writeEmbedded(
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
  paged: paged,
);
