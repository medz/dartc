import 'dart:io';

import 'fetched.dart';
import 'options.dart';
import 'usage.dart';

/// Thrown where the name of a package was meant to be that of a [command].
final class const Mistaken(final Command command) implements Exception;

/// What to do in place of the command [name], which people know from other
/// tools or dartc will need, so that it is not the package of that name. Null
/// for all others.
String? _insteadOf(String name) => switch (name) {
  'analyze' => 'To find errors, run "dartc check".',
  'new' => 'To start a project, run "dartc init".',
  'compile' => 'To compile a program, run "dartc build".',
  'get' || 'pub' => 'To install packages, run "dartc install".',
  'upgrade' => 'To update packages, run "dartc update".',
  'version' => 'For the version, run "dartc --version".',
  'fix' || 'format' || 'publish' || 'self' => 'dartc does not do this yet.',
  _ => null,
};

/// Throws if [name], which stands where a command can and is no package of the
/// project, is likely to be meant as one: a [Mistaken] if the user says so,
/// and a [UsageError] if nobody can be asked.
void heedMistake(String name) {
  final asPackage = 'To run the package $name, run "dartc run $name".';
  if (_insteadOf(name) case final advice?) {
    throw UsageError('There is no command "$name".\n$advice\n$asPackage');
  }
  for (final command in Command.values) {
    if (!isNear(name, command.name)) continue;
    // Who ran the package before means it.
    if (wasFetched(name)) return;
    final known = File('$cache/commands/$name');
    if (known.existsSync()) {
      stderr.writeln('"$name" is taken for "${command.name}".');
      throw Mistaken(command);
    }
    if (stdin.hasTerminal && stderr.hasTerminal) {
      stderr.write('Did you mean the command "${command.name}"? [Y/n] ');
      switch (stdin.readLineSync()?.trim().toLowerCase()) {
        case 'n' || 'no':
          return;
        case '' || 'y' || 'yes':
          known.createSync(recursive: true);
          throw Mistaken(command);
      }
    }
    throw UsageError(
      'There is no command "$name".\n'
      'If you mean "${command.name}", run "dartc ${command.name}".\n'
      '$asPackage',
    );
  }
}

/// Tells [errors] how to compile if [arguments] run a program but compiled it
/// before dartc 0.10.0, when `build` was the command without a name.
void adviseToBuild(List<String> arguments, Arguments given, StringSink errors) {
  final name = given.sources.firstOrNull;
  if (given.isNamed || name == null || !name.endsWith('.dart')) return;
  final Arguments build;
  try {
    build = Arguments([Command.build.name, ...arguments]);
  } on UsageError {
    return;
  }
  if (!build.has(.output) || build.sources.length > 1) return;
  final all = arguments.join(' ');
  errors.writeln(
    'This runs the program and passes what follows its name to it.\n'
    'To compile it, run "dartc build $all".\n'
    'To run it without this message, write "dartc run $all".',
  );
}

/// Whether one letter that is missing, extra or another one, or two that are
/// swapped, is all that tells [a] from [b].
bool isNear(String a, String b) {
  if (a.length > b.length) return isNear(b, a);
  var i = 0;
  while (i < a.length && a[i] == b[i]) {
    i++;
  }
  final rest = b.substring(i);
  if (a.length < b.length) return a.substring(i) == rest.substring(1);
  if (rest.isEmpty) return false;
  final own = a.substring(i);
  return own.substring(1) == rest.substring(1) ||
      rest.length > 1 && own == '${rest[1]}${rest[0]}${rest.substring(2)}';
}
