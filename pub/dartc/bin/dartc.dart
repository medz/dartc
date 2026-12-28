import 'dart:io';

import 'package:dartc/src/native_bindings.dart';

const _notBundled = '''
dartc: the compiler library is not loaded. `dart pub global activate` does not
run the build hook that bundles it. Install dartc in one of these ways instead:

  dart pub global deactivate dartc && dart install dartc
  dart run dartc@ build hello.dart -o hello''';

void main(List<String> arguments) {
  try {
    exitCode = runCompilerCommand(arguments);
  } on ArgumentError catch (error) {
    // What the VM throws for a native function of an asset it was not given.
    if (!'${error.message}'.contains("'package:dartc/")) rethrow;
    stderr.writeln(_notBundled);
    exitCode = 1;
  }
}
