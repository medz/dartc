import 'dart:async';
import 'dart:io';

import 'package:dartc/src/program.dart';

/// Runs the dartc of this version with [arguments].
Future<void> main(List<String> arguments) async {
  if (Platform.environment.containsKey(askedVersion)) {
    stderr.writeln('dartc: this is the command of package:dartc.');
    exitCode = 1;
    return;
  }
  Process? process;
  // A terminal tells both of an interrupt, and what dartc then does counts. What
  // ends only this process has to end dartc as well.
  final heard = [
    ProcessSignal.sigint.watch().listen((signal) {
      if (process == null) exit(128 + signal.signalNumber);
    }),
    if (!Platform.isWindows)
      for (final signal in [ProcessSignal.sigterm, ProcessSignal.sighup])
        signal.watch().listen((signal) {
          if (process == null) exit(128 + signal.signalNumber);
          process.kill(signal);
        }),
  ];
  try {
    process = await Process.start(
      await findDartc(),
      arguments,
      mode: .inheritStdio,
    );
    final code = await process.exitCode;
    // As shells tell of a signal that ended a program.
    exitCode = code < 0 && !Platform.isWindows ? 128 - code : code;
  } on ProcessException catch (error) {
    stderr.writeln('dartc: ${error.message}');
    exitCode = 1;
  } finally {
    await [for (final each in heard) each.cancel()].wait;
  }
}
