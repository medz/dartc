import 'dart:io';

import 'package:dartc_command/dartc_command.dart';
import 'package:dartc_sources/dartc_sources.dart';

/// Runs the command from a checkout, whose `dart:` libraries it reads.
Future<void> main(List<String> arguments) async {
  final checkout = Platform.script.resolve('../../../');
  exitCode = await runCommand(
    arguments,
    StandardLibraries.read(checkout),
    output: stdout,
    errors: stderr,
  );
}
