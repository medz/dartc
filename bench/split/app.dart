// The start of a tool with two features. See ../split.md.
import 'dart:io';

import 'format.dart' deferred as format;
import 'read.dart' deferred as read;

Future<void> main(List<String> arguments) async {
  final watch = Stopwatch()..start();
  for (final step in arguments) {
    watch.reset();
    final result = switch (step) {
      'read' => await read.loadLibrary().then((_) => read.keys()),
      _ => await format.loadLibrary().then((_) => format.declarations(step)),
    };
    final memory = ProcessInfo.currentRss >> 10;
    print('$result in ${watch.elapsedMicroseconds} us, $memory KiB');
  }
  if (arguments.isEmpty) print('${ProcessInfo.currentRss >> 10} KiB');
}
