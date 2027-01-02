import 'dart:io';

import 'options.dart';
import 'packages.dart';

/// The version of `dart_style` that formats, whatever a project depends on, so
/// that everyone with the same dartc gets the same text.
const formatterVersion = '3.1.14';

/// What runs the formatter on what [given] names, or else on the project here.
Arguments formatter(Arguments given) {
  final own = projectHere;
  final here = own == null || own == Directory.current.path ? '.' : own;
  return Arguments([
    'run',
    'dart_style:format@$formatterVersion',
    if (given.has(.check)) ...['--output=none', '--set-exit-if-changed'],
    if (given.sources.isEmpty) here else ...given.sources,
  ]);
}
