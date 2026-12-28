import 'dart:io';

import 'fetched.dart';
import 'options.dart';
import 'usage.dart';

/// Thrown where the name of a package was meant to be that of a [command].
final class const Mistaken(final Command command) implements Exception;

/// Names that people know from other tools, or that dartc will need, and what
/// to run for them. The package of such a name is not what they mean.
const _elsewhere = {
  'analyze': 'To find errors, run "dartc check".',
  'compile': 'To compile a program, run "dartc build".',
  'get': _install,
  'help': 'For the commands, run "dartc --help".',
  'pub': _install,
  'upgrade': 'To update packages, run "dartc update".',
  'version': 'For the version, run "dartc --version".',
  'create': null,
  'fix': null,
  'format': null,
  'publish': null,
  'self': null,
};
const _install = 'To install packages, run "dartc install".';

/// Throws if [name], which stands where a command can and is no package of the
/// project, is likely to be meant as one: a [Mistaken] if the user says so,
/// and a [UsageError] if nobody can be asked.
void heedMistake(String name) {
  final asPackage = 'To run the package $name, run "dartc run $name".';
  if (_elsewhere.containsKey(name)) {
    throw UsageError(
      'There is no command "$name".\n'
      '${_elsewhere[name] ?? 'dartc does not do this yet.'}\n$asPackage',
    );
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
