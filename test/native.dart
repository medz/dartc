import 'package:test/test.dart';

import 'assets_test.dart' as assets;
import 'collection_test.dart' as collection;
import 'command_test.dart' as command;
import 'crossing_test.dart' as crossing;
import 'hooks_test.dart' as hooks;
import 'iteration_test.dart' as iteration;
import 'library_test.dart' as libraries;
import 'ownership_test.dart' as ownership;
import 'parallel_calls_test.dart' as calls;
import 'parallel_test.dart' as parallel;

/// Compile the test driver once per host and share the analyzed libraries.
void main(List<String> args) {
  final suites = {
    'collection': collection.main,
    'crossing': crossing.main,
    'ownership': ownership.main,
    'iteration': iteration.main,
    'parallel': parallel.main,
    'calls': calls.main,
    'libraries': libraries.main,
    'command': command.main,
    'assets': assets.main,
    'hooks': hooks.main,
  };
  if (args.isEmpty) throw ArgumentError('Expected a native test suite');
  for (final name in args) {
    group(name, suites[name]!);
  }
}
