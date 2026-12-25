/// Prints how fast each algorithm is, in the best of some rounds.
///
///     dartc benchmark/speed.dart -o speed && ./speed
///     dart compile exe benchmark/speed.dart -o speed && ./speed
///
/// Arguments select algorithms by the start of their names.
library;

import 'dart:typed_data';

import 'package:tls/src/hash.dart';

/// As much as a record of TLS holds.
final _record = Uint8List(16384);

/// What takes [_record] at once.
final _streams = <String, void Function()>{
  'SHA-256': () => (Sha256()..add(_record)).close(),
  'SHA-384': () => (Sha512.sha384()..add(_record)).close(),
};

void main(List<String> arguments) {
  bool chosen(String name) =>
      arguments.isEmpty || arguments.any(name.startsWith);
  for (final MapEntry(key: name, value: run) in _streams.entries) {
    if (!chosen(name)) continue;
    final rate = _record.length / _microseconds(run);
    print('$name: ${rate.round()} MB/s');
  }
}

/// How long [run] takes in the fastest of 20 rounds of 20 milliseconds.
double _microseconds(void Function() run) {
  var best = double.infinity;
  for (var round = 0; round < 20; round++) {
    final watch = Stopwatch()..start();
    var runs = 0;
    do {
      run();
      runs++;
    } while (watch.elapsedMilliseconds < 20);
    final each = watch.elapsedMicroseconds / runs;
    if (each < best) best = each;
  }
  return best;
}
