import 'dart:convert';
import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';

/// Writes an entry point that carries the patched SDK for every target.
Future<File> writeEmbedded(String name, String imports, String body) async {
  final files = await packagedSdkFiles();
  final sdks = [
    for (final target in Target.values)
      for (final provider in TlsProvider.values)
        sdkFor(target, files, tlsProvider: provider),
  ];
  String literal(Object value) => jsonEncode(value).replaceAll(r'$', r'\$');
  final directory = Directory('.dart_tool/dartc')..createSync(recursive: true);
  return File('${directory.path}/$name.dart')..writeAsStringSync('''
import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/source.dart';
$imports
final _sdk = SdkArchive(${literal(SdkArchive.pack(sdks))}, const ${literal(sdks.first.assets)});

SdkSources embeddedSdk(CompileOptions options) =>
    _sdk.view(options.target.index * TlsProvider.values.length + options.tlsProvider.index)
        .withEnvironment(options.environment);

$body''');
}
