/// Compilation from Dart source to executable files and libraries.
library;

export 'package:dartc/compiler_api.dart'
    show CompileOptions, LibraryKind, hostTarget, writeOutput, writeProgram;
export 'package:dartc_driver/dartc_driver.dart' show SsaObjectContract;

export 'src/driver/command.dart';
export 'src/driver/compile.dart';
export 'src/driver/packaged.dart';
export 'src/driver/sdk.dart';
