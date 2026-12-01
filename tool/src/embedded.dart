import 'dart:io';

import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/source.dart';

/// Writes a program called [name] that has the sources of the SDK inside as
/// `sdkFiles`, with [imports] and [body] after them, and gives its file.
///
/// Such a program needs no other files, so it can be compiled to one
/// executable.
Future<File> writeEmbedded(String name, String imports, String body) async {
  // Generated files are found by the package's own configuration there.
  final directory = Directory('.dart_tool/dartc')..createSync(recursive: true);
  final files = await packagedSdkFiles(), sources = <String, String>{};
  final assets = StringBuffer();
  for (final MapEntry(:key, :value) in files.entries) {
    if (key.endsWith('.asset')) {
      assets.writeln("  '$key': '$value',");
    } else {
      sources[key] = value;
    }
  }
  return File('${directory.path}/$name.dart')..writeAsStringSync('''
import 'package:dartc_compiler/source.dart';
$imports
const _sdk = '${packSdkFiles(sources)}';

/// The sources of the SDK.
SdkFiles get sdkFiles => unpackSdkFiles(_sdk)..addAll(const {
$assets});

$body''');
}
