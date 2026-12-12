import 'dart:io';

import 'package:dartc_driver/dartc_driver.dart' show readRuntimePatches;

/// SDK files by their paths.
typedef SdkFiles = Map<String, String>;

/// Official sources that are for other systems only.
final _unused = RegExp(
  r'^std/lib/(?:html/dart2js|indexed_db|js\w*|svg|web_\w+|_wasm|'
  r'_internal/(?:js|wasm|ddc_runtime|fix_data)\w*)/',
);

/// The sources in these directories.
SdkFiles readSdkFiles({
  required Directory std,
  required Directory native,
  required Directory heap,
}) {
  final files = <String, String>{};
  void read(String name, Directory directory) {
    final from = directory.uri.path;
    for (final file in directory.listSync(recursive: true).whereType<File>()) {
      final path = '$name/${file.uri.path.substring(from.length)}';
      final isSource = path.endsWith('.dart') || path.endsWith('.json');
      if (!isSource && path != 'std/version' || _unused.hasMatch(path)) {
        continue;
      }
      files[path] = file.readAsStringSync();
    }
  }

  read('std', std);
  read('native', native);
  read('heap', heap);
  // The native patch directory is src/sdk/native in the build checkout.
  files.addAll(readRuntimePatches(native.uri.resolve('../../../')));
  return {for (final path in files.keys.toList()..sort()) path: files[path]!};
}
