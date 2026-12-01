/// Compilation from Dart source to executable files and libraries.
library;

export 'package:dartc/compiler_api.dart'
    show
        CompileOptions,
        LibraryKind,
        TlsProvider,
        hostTarget,
        writeOutput,
        writeProgram;

export 'src/driver/command.dart';
export 'src/driver/compile.dart';
export 'src/driver/packaged.dart';
export 'src/driver/sdk.dart';
export 'src/driver/sizes.dart';
