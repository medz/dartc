import 'dart:io';

/// Dart implementations the driver puts into the target's standard libraries.
/// They are read from the build checkout, never by the generated program.
Map<String, String> readRuntimePatches(Uri checkout) => {
  'native/_internal/io_queue.dart': File.fromUri(
    checkout.resolve('pub/dartc_runtime/lib/io_queue.dart'),
  ).readAsStringSync(),
};
