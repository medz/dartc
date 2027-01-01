part of '../dartc_driver.dart';

/// A file with the source and line of each call in a program for [target]. Its
/// own section has [lines] with all places that a call can stand for.
Uint8List _debugFile(_CallLines lines, Target target) {
  final calls = <int>[], found = <int>[];
  for (final (i, place) in lines._found.indexed) {
    // Where a function starts is no call.
    final (_, line, around, _) = lines._frames[place - 1];
    if (line == 0 && around == 0) continue;
    calls.add(lines._keys[i]);
    found.add(place);
  }
  return writeDebugFile(
    target.architecture == .arm64 ? .arm64 : .x64,
    length: lines._length,
    starts: lines.starts,
    names: lines.names,
    calls: calls,
    found: found,
    places: lines._frames,
    section: Symbolizer.callsSection,
    bytes: lines.table(first: lines._first, others: true),
  );
}
