import 'dart:io';

import 'package:dartc/src/native_bindings.dart';

void main(List<String> arguments) {
  exitCode = runCompilerCommand(arguments);
}
