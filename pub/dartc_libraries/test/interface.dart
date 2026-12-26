/// Writes the public interface that each `dart:` library declares to
/// `interface/`, where a review sees what a change does to programs.
///
/// Usage, in pub/dartc_libraries: dart run test/interface.dart [<sdk>]
///
/// With the directory of any Dart SDK, it writes nothing. It prints what that
/// one declares and `interface/` does not, and the reverse, to tell which
/// declarations are new there.
library;

import 'dart:io';

import 'package:dartc_sources/dartc_sources.dart';

import 'support/interface.dart';
import 'support/session.dart';

void main(List<String> arguments) {
  final other = arguments.firstOrNull;
  final program = other == null ? openLibraries() : openSdk(other);
  final interfaces = Interfaces(program);
  for (final name in StandardLibraries.public) {
    final lines = interfaces.linesOf(program.standard(name));
    final file = interfaceOf(name);
    if (other == null) {
      file
        ..createSync(recursive: true)
        ..writeAsStringSync('${lines.join('\n')}\n');
    } else {
      differences(
        file.readAsLinesSync(),
        lines,
      ).forEach((line) => stdout.writeln('dart:$name $line'));
    }
  }
}
