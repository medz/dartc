import 'dart:io';

import 'package:dartc_packages/dartc_packages.dart';
import 'package:dartc_sources/dartc_sources.dart';

const _usage = '''
Get the packages that a program depends on.

Usage: dartc pub get [--enforce-lockfile]
       dartc pub add [dev:|override:]<package>[@<descriptor>] ...
       dartc pub remove <package> ...
       dartc pub upgrade [--major-versions] [<package> ...]

Finds versions of all packages that the pubspec.yaml here or above needs, and
writes them to pubspec.lock. The versions in that file stay as long as they fit.
Packages go to the same cache as those of dart pub, and .dart_tool tells dartc
and the tools of the Dart SDK where they are.

add      Write packages to pubspec.yaml, with the latest versions that fit or
         what that says, as in http@^1.0.0 or "near@{path: ../near}".
remove   Take packages out of pubspec.yaml.
upgrade  Go to the latest versions of all packages, or of those named.

Options:
  --enforce-lockfile      Fail if pubspec.lock does not have the versions that
                          are needed, and leave it as it is.
  --major-versions        Go beyond what pubspec.yaml allows, and change that.
  -h, --help              Show this help.''';

/// Does what the [arguments] after `dartc pub` tell, and gives the exit code.
Future<int> runPub(
  List<String> arguments,
  StringSink output,
  StringSink errors,
) async {
  int refuse(String message) {
    errors.writeln('$message\nRun "dartc pub --help" for what it can do.');
    return 64;
  }

  if (arguments.isEmpty) {
    errors.writeln(_usage);
    return 64;
  }
  final [command, ...rest] = arguments;
  final isKnown = const {'get', 'add', 'remove', 'upgrade'}.contains(command);
  final names = <String>[];
  var keepsLock = false, goesBeyond = false;
  for (final argument in isKnown ? rest : arguments) {
    switch (argument) {
      case '-h' || '--help':
        output.writeln(_usage);
        return 0;
      case '--enforce-lockfile' when command == 'get':
        keepsLock = true;
      case '--major-versions' when command == 'upgrade':
        goesBeyond = true;
      case _ when isKnown && command != 'get' && !argument.startsWith('-'):
        names.add(argument);
      default:
        return refuse('dartc pub does not know $argument.');
    }
  }
  if (names.isEmpty && (command == 'add' || command == 'remove')) {
    return refuse('Name a package, as in dartc pub $command http.');
  }
  try {
    await getPackages(
      Directory.current.path,
      language: StandardLibraries.language,
      keepsLock: keepsLock,
      change: switch (command) {
        'add' => Change(added: [for (final name in names) additionOf(name)]),
        'remove' => Change(removed: names),
        'upgrade' => Change(upgraded: names, goesBeyond: goesBeyond),
        _ => const Change(),
      },
      output: output,
    );
    return 0;
  } on Exception catch (failure) {
    errors.writeln(failure);
    return 1;
  }
}
