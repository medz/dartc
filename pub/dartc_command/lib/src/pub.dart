import 'dart:io';

import 'package:dartc_packages/dartc_packages.dart';
import 'package:dartc_sources/dartc_sources.dart';

const _usage = '''
Get the packages that a program depends on.

Usage: dartc pub get [options]

Finds versions of all packages that the pubspec.yaml here or above needs, and
writes them to pubspec.lock. The versions in that file stay as long as they fit.
Packages go to the same cache as those of dart pub, and .dart_tool tells dartc
and the tools of the Dart SDK where they are.

Options:
  --enforce-lockfile      Fail if pubspec.lock does not have the versions that
                          are needed, and leave it as it is.
  -h, --help              Show this help.''';

/// Does what the [arguments] after `dartc pub` tell, and gives the exit code.
Future<int> runPub(
  List<String> arguments,
  StringSink output,
  StringSink errors,
) async {
  var keepsLock = false;
  if (arguments.isEmpty) {
    errors.writeln(_usage);
    return 64;
  }
  final isGet = arguments.first == 'get';
  for (final argument in arguments.skip(isGet ? 1 : 0)) {
    switch (argument) {
      case '-h' || '--help':
        output.writeln(_usage);
        return 0;
      case '--enforce-lockfile' when isGet:
        keepsLock = true;
      default:
        errors.writeln(
          'dartc pub does not know $argument.\n'
          'Run "dartc pub --help" for what it can do.',
        );
        return 64;
    }
  }
  try {
    await getPackages(
      Directory.current.path,
      language: StandardLibraries.language,
      keepsLock: keepsLock,
      output: output,
    );
    return 0;
  } on Exception catch (failure) {
    errors.writeln(failure);
    return 1;
  }
}
