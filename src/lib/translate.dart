/// Translation of resolved source to the Dart-level representation.
library;

export 'src/translate/reasons.dart' show Reason, Reasons;
export 'src/translate/translate.dart'
    show libraryInterface, translateExports, translateLibrary, translateProgram;
