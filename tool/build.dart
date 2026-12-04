import 'dart:io';

import 'src/embedded.dart';
import 'src/size.dart';

const _usage = 'Usage: dart run tool/build.dart [--with=<dartc>] [output]';

/// Builds the compiler as one program that needs no other files, with the
/// official compiler or with one that was built here.
Future<void> main(List<String> arguments) async {
  final withOption = arguments.where((a) => a.startsWith('--with='));
  final rest = arguments.where((a) => !a.startsWith('-'));
  if (withOption.length > 1 ||
      rest.length > 1 ||
      withOption.length + rest.length != arguments.length) {
    stderr.writeln(_usage);
    exit(64);
  }
  final own = withOption.firstOrNull?.substring('--with='.length);
  final output = File(rest.firstOrNull ?? 'build/dartc');
  await buildCompiler(await writeCommandEntry(), output, withCompiler: own);
}

/// Builds the standalone driver from this checkout.
Future<void> buildCompiler(
  File entry,
  File output, {
  String? withCompiler,
}) async {
  output.parent.createSync(recursive: true);
  final result = withCompiler == null
      ? Process.runSync(Platform.resolvedExecutable, [
          'compile',
          'exe',
          entry.path,
          '-o',
          output.path,
        ])
      : Process.runSync(withCompiler, [entry.path, '-o', output.path]);
  if (result.exitCode != 0) {
    stderr.write('${result.stdout}${result.stderr}');
    exit(1);
  }
  reportBuilt(output);
}
