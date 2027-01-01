/// The `dartc` command, and the entry of the library behind `package:dartc`.
library;

export 'src/build.dart' show Rebuilds, buildExecutable, buildLibrary;
export 'src/command.dart' show runCommand;
export 'src/files.dart' show writeExecutable, writeLibrary, writeProgram;
export 'src/request.dart' show Answer, answerRequest;
