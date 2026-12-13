/// Resolved Dart source and the problems found in it.
library;

export 'package:dartc/compiler_api.dart' show CompileFailure, SourceProblem;

export 'src/source/archive.dart';
export 'src/source/library.dart'
    show SourceLibrary, SourceProgram, SourceSnapshot, SourceUnit, loadProgram;
export 'src/source/sdk.dart';
export 'src/source/sdk_files.dart' show SdkFiles, readSdkFiles;
